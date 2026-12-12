import { Injectable, BadRequestException, Logger } from '@nestjs/common';
import sharp from 'sharp';

const MAX_INPUT_BYTES = 15 * 1024 * 1024;
const DEFAULT_MAX_EDGE = 1600;
const WEBP_QUALITY = 82;

@Injectable()
export class ImageOptimizationService {
  private readonly logger = new Logger('ImageOptimization');

  /**
   * Redimensionne (fit inside), supprime métadonnées EXIF, encode WebP.
   * Entrée : data URL `data:image/...;base64,...`
   */
  async optimizeDataUrl(dataUrl: string): Promise<{
    dataUrl: string;
    mimeType: string;
    bytesBefore: number;
    bytesAfter: number;
  }> {
    const trimmed = (dataUrl ?? '').trim();
    const m = /^data:([^;]+);base64,(.+)$/i.exec(trimmed);
    if (!m) {
      throw new BadRequestException('Format attendu : data URL base64 (data:image/...;base64,...).');
    }
    const inputMime = m[1].trim().toLowerCase();
    if (!inputMime.startsWith('image/')) {
      throw new BadRequestException('Le fichier doit être une image.');
    }
    let buffer: Buffer;
    try {
      buffer = Buffer.from(m[2], 'base64');
    } catch {
      throw new BadRequestException('Base64 invalide.');
    }
    if (buffer.length > MAX_INPUT_BYTES) {
      throw new BadRequestException(
        `Image trop volumineuse (max ${Math.round(MAX_INPUT_BYTES / (1024 * 1024))} Mo décodés).`,
      );
    }

    const bytesBefore = buffer.length;

    try {
      const pipeline = sharp(buffer, { failOn: 'truncated' })
        .rotate()
        .resize(DEFAULT_MAX_EDGE, DEFAULT_MAX_EDGE, {
          fit: 'inside',
          withoutEnlargement: true,
        })
        .webp({ quality: WEBP_QUALITY, effort: 4 });

      const out = await pipeline.toBuffer();
      const bytesAfter = out.length;
      const outDataUrl = `data:image/webp;base64,${out.toString('base64')}`;

      return {
        dataUrl: outDataUrl,
        mimeType: 'image/webp',
        bytesBefore,
        bytesAfter,
      };
    } catch (e) {
      this.logger.warn(`optimizeDataUrl: ${e instanceof Error ? e.message : String(e)}`);
      throw new BadRequestException(
        'Impossible de traiter cette image (format non supporté ou fichier corrompu).',
      );
    }
  }

  /**
   * ⭐ PERF 2026-12 — Redimensionnement GÉNÉRIQUE paramétrable (photos élèves
   *    / personnel, vignettes de listes).
   *
   *    Contexte plaintes « les données mettent plusieurs minutes à charger » :
   *    les photos étaient stockées en base64 PLEINE TAILLE (jusqu'à 5 Mo,
   *    parfois 2,1 Mo en production) dans StudentPhoto.originalUrl/hdUrl/
   *    thumbnailUrl ET Student.photoUrl → chaque réponse de liste (et chaque
   *    pull de sync) transportait la bibliothèque photo complète de l'école.
   *
   *    Contrat :
   *      - si l'image est déjà ≤ maxEdge ET ≤ maxBytes → renvoyée TELLE QUE
   *        (aucune ré-encodage inutile) ;
   *      - sinon redimensionnée `fit inside` (sans agrandissement), EXIF
   *        retiré, rotation appliquée, encodée en WebP (ou JPEG si demandé)
   *        à la qualité donnée ;
   *      - FAIL-OPEN : toute erreur sharp renvoie l'entrée inchangée (une
   *        photo doit toujours pouvoir être enregistrée).
   */
  async resizeDataUrl(
    dataUrl: string,
    opts?: { maxEdge?: number; quality?: number; format?: 'webp' | 'jpeg'; maxBytes?: number },
  ): Promise<string> {
    const maxEdge = opts?.maxEdge ?? 1024;
    const quality = opts?.quality ?? 80;
    const format = opts?.format ?? 'webp';
    const maxBytes = opts?.maxBytes ?? 60 * 1024; // déjà petite → on ne retouche pas

    const trimmed = (dataUrl ?? '').trim();
    const m = /^data:([^;]+);base64,(.+)$/i.exec(trimmed);
    if (!m) return trimmed; // URL http(s) ou valeur non-image → telle quelle

    const inputMime = m[1].trim().toLowerCase();
    if (!inputMime.startsWith('image/')) return trimmed;

    let buffer: Buffer;
    try {
      buffer = Buffer.from(m[2], 'base64');
    } catch {
      return trimmed;
    }

    // Déjà assez petite : ne PAS re-encoder (gain de CPU au backfill)
    if (buffer.length <= maxBytes) return trimmed;

    try {
      const pipeline = sharp(buffer, { failOn: 'truncated' })
        .rotate()
        .resize(maxEdge, maxEdge, { fit: 'inside', withoutEnlargement: true });

      const out =
        format === 'jpeg'
          ? await pipeline.jpeg({ quality }).toBuffer()
          : await pipeline.webp({ quality, effort: 4 }).toBuffer();

      // Garde-fou : si le ré-encodage ne réduit RIEN (image déjà optimale),
      // garder l'original (évite de gonfler les données).
      if (out.length >= buffer.length && buffer.length <= maxBytes * 20) {
        return trimmed;
      }
      return `data:image/${format};base64,${out.toString('base64')}`;
    } catch (e) {
      // FAIL-OPEN : on n'empêche jamais un upload d'image à cause du resize.
      this.logger.warn(
        `resizeDataUrl(${maxEdge}px) : ${e instanceof Error ? e.message : String(e)} — image originale conservée`,
      );
      return trimmed;
    }
  }
}
