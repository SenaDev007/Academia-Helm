/**
 * ============================================================================
 * WHATSAPP PHONE SERVICE — Normalisation multi-pays (CDC YEHI OR Tech §17)
 * ============================================================================
 *
 * Règle absolue : AUCUN indicatif national figé dans le code. Le pays de
 * l'école (Country.phonePrefix + libphonenumber-js) pilote l'interprétation
 * des numéros locaux. L'ajout d'un pays = une ligne dans `countries`.
 *
 * Stockage : E.164 (+2290161231487). Envoi Meta : sans le « + ».
 * Un numéro saisi avec indicatif international complet garde SON indicatif
 * même s'il diffère de celui de l'école (CDC §17.2.3).
 *
 * La bibliothèque libphonenumber-js gère les migrations de numérotation
 * (Bénin 8 → 10 chiffres, etc.) — cf. CDC §17.2.5.
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { parsePhoneNumberFromString, CountryCode } from 'libphonenumber-js';
import { PrismaService } from '../../database/prisma.service';

export interface NormalizedPhone {
  ok: boolean;
  /** E.164 avec « + » (stockage), ex. +2290161231487 */
  e164?: string;
  /** Sans « + » (envoi Meta / bouton wa.me), ex. 2290161231487 */
  digits?: string;
  /** Motif d'échec éventuel */
  reason?: string;
  /** Indicatif pays détecté (diagnostic, jamais utilisé pour l'envoi) */
  countryIso?: string;
}

/** Fallback par défaut si l'école n'a pas de pays renseigné (Bénin, siège). */
const DEFAULT_COUNTRY_ISO = 'BJ';

@Injectable()
export class WhatsappPhoneService {
  private readonly logger = new Logger(WhatsappPhoneService.name);

  constructor(private readonly prisma: PrismaService) {}

  /**
   * Résout le code ISO du pays d'une école :
   * 1. tenant.countryId → countries.code (source autoritaire, CDC §17.1) ;
   * 2. fallback TenantIdentityProfile.country (string) ;
   * 3. fallback BJ.
   */
  async resolveTenantCountryIso(tenantId: string): Promise<string> {
    try {
      const tenant = await this.prisma.tenant.findUnique({
        where: { id: tenantId },
        select: {
          countryId: true,
          country: { select: { code: true, isActive: true } },
          identityProfiles: {
            where: { isActive: true },
            orderBy: { version: 'desc' },
            select: { country: true },
            take: 1,
          },
        },
      });
      if (tenant?.country?.code && tenant.country.isActive) {
        return tenant.country.code;
      }
      const profileCountry = tenant?.identityProfiles?.[0]?.country;
      if (profileCountry && /^[A-Z]{2}$/.test(profileCountry)) {
        return profileCountry;
      }
    } catch (e: any) {
      this.logger.warn(`resolveTenantCountryIso(${tenantId}) : ${e?.message}`);
    }
    return DEFAULT_COUNTRY_ISO;
  }

  /**
   * Normalise un numéro pour l'envoi (CDC §15.3 + §17.2).
   * @param raw numéro saisi (local ou international, espaces/tirets autorisés)
   * @param tenantCountryIso pays de l'école (contexte d'interprétation)
   */
  normalize(raw: string | null | undefined, tenantCountryIso: string): NormalizedPhone {
    if (!raw || typeof raw !== 'string') {
      return { ok: false, reason: 'Numéro absent' };
    }
    let candidate = raw.trim();
    if (!candidate) {
      return { ok: false, reason: 'Numéro vide' };
    }

    // 1. Retirer espaces, tirets, parenthèses et points (les « + » et 00 sont gérés par libphonenumber).
    candidate = candidate.replace(/[\s\-().\/]/g, '');

    // 2. Préfixe international 00 → + (format international classique).
    if (candidate.startsWith('00')) {
      candidate = `+${candidate.slice(2)}`;
    }

    // 3. Un « + » déjà présent = indicatif international explicite (CDC §17.2.3).
    const hasExplicitIntl = candidate.startsWith('+');
    if (!hasExplicitIntl) {
      // Numéro saisi avec l'indicatif national collé sans « + » mais plus long que le
      // format national du pays → on lui rend son « + » pour que libphonenumber le
      // reconnaisse comme international. Sinon il reste local et s'interprète
      // avec le pays de l'école.
      const countryMeta = this.getCountryCallingCodeSafe(tenantCountryIso);
      if (countryMeta && candidate.startsWith(countryMeta) && candidate.length > countryMeta.length + 6) {
        candidate = `+${candidate}`;
      }
    }

    // 4. Interprétation avec le pays de l'école (jamais d'indicatif figé, CDC §17.2).
    const iso = (tenantCountryIso || DEFAULT_COUNTRY_ISO) as CountryCode;
    const parsed = parsePhoneNumberFromString(candidate, iso);
    if (!parsed) {
      return { ok: false, reason: 'Numéro invalide : format non reconnu' };
    }
    if (!parsed.isValid()) {
      return { ok: false, reason: 'Numéro invalide : longueur ou préfixe incorrect', countryIso: parsed.country };
    }
    const e164 = parsed.number; // +XXXXXXXXX
    return {
      ok: true,
      e164,
      digits: e164.replace(/\+/g, ''),
      countryIso: parsed.country,
    };
  }

  /** Suffixe du bouton wa.me (paramètre URL du modèle) : numéro sans « + ». */
  toWaMeSuffix(e164: string): string {
    return e164.replace(/\+/g, '');
  }

  private getCountryCallingCodeSafe(iso: string): string | null {
    try {
      // eslint-disable-next-line @typescript-eslint/no-var-requires
      const { getCountryCallingCode } = require('libphonenumber-js');
      const code = getCountryCallingCode(iso as CountryCode);
      return code || null;
    } catch {
      return null;
    }
  }

  /**
   * Validation par lot pour l'administration : liste de numéros bruts + pays.
   * Utilisée pour « valider les règles avec quelques numéros réels de parents » (CDC §17.2.6).
   */
  async validateBatch(items: { phone: string; tenantId: string }[]): Promise<
    Array<{ input: string; tenantId: string; ok: boolean; e164?: string; reason?: string }>
  > {
    const cache = new Map<string, string>();
    const out: Array<{ input: string; tenantId: string; ok: boolean; e164?: string; reason?: string }> = [];
    for (const item of items) {
      let iso = cache.get(item.tenantId);
      if (!iso) {
        iso = await this.resolveTenantCountryIso(item.tenantId);
        cache.set(item.tenantId, iso);
      }
      const res = this.normalize(item.phone, iso);
      out.push({ input: item.phone, tenantId: item.tenantId, ok: res.ok, e164: res.e164, reason: res.reason });
    }
    return out;
  }
}
