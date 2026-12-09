/**
 * ============================================================================
 * WHATSAPP MARGINS SERVICE — Tableau de marge super admin (CDC YEHI OR Tech §8)
 * ============================================================================
 *
 * Données INTERNES de YEHI OR Tech — JAMAIS exposées aux écoles ni au site
 * public (CDC §16.4). Accessible uniquement via le back-office plateforme
 * (proxy /platform vérifié par le cookie academia_admin_session).
 *
 * Par école et par mois (CDC §8) :
 *   - crédits vendus (grants + recharges du plan, journal de crédits) ;
 *   - crédits consommés (débits définitifs) ;
 *   - nombre de messages par catégorie (Utility / Marketing) ;
 *   - coût Meta estimé : messages × tarif `whatsapp_rates` × taux de change
 *     (`whatsapp_config.usd_to_xof`) — ou coût réel par crédit (creditCostXof) ;
 *   - revenu encaissé (paiements confirmés — espèces/OTP depuis le lot 225, FeexPay historique) ;
 *   - marge brute = revenu − coût Meta estimé ;
 *   - taux de reclassement Marketing par école (alerte si > 5 %, CDC §8).
 * Export CSV (CDC §8).
 * ============================================================================
 */

import { Injectable } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';

export interface SchoolMarginRow {
  tenantId: string;
  tenantName: string;
  planName: string;
  billingCycle: string;
  subscriptionStatus: string;
  creditsSold: number; // quotas accordés sur la période (grants du plan)
  topupsSold: number; // recharges achetées (crédits)
  creditsConsumed: number; // débits définitifs (messages délivrés)
  messagesUtility: number;
  messagesMarketing: number;
  messagesOther: number;
  metaCostXof: number; // coût Meta estimé
  revenueXof: number; // revenu encaissé (paiements confirmés)
  marginXof: number;
  marginPct: number;
  marketingReclassificationPct: number;
  alert: string | null; // alerte si reclassement > 5 % (CDC §8)
}

@Injectable()
export class WhatsappMarginsService {
  constructor(private readonly prisma: PrismaService) {}

  async getMargins(month?: string): Promise<{ month: string; rows: SchoolMarginRow[]; totals: Omit<SchoolMarginRow, 'tenantId' | 'tenantName' | 'planName' | 'billingCycle' | 'subscriptionStatus'>; config: { creditCostXof: number; usdToXof: number; metaDailyLimit: number } }> {
    const monthKey = month || new Date().toISOString().slice(0, 7);
    const start = new Date(`${monthKey}-01T00:00:00.000Z`);
    const end = new Date(start);
    end.setMonth(end.getMonth() + 1);

    const config = await this.prisma.whatsappConfig.findFirst();
    const rates = await this.prisma.whatsappRate.findMany({ where: { isActive: true } });
    const rateByCat: Record<string, number> = {};
    for (const r of rates) rateByCat[r.category] = r.usdPerMessage;
    const usdToXof = config?.usdToXof ?? 600;
    const creditCostXof = config?.creditCostXof ?? 2.6;

    // Souscriptions actives/récentes (une ligne par école).
    const subs = await this.prisma.schoolWhatsappSubscription.findMany({
      include: { plan: true, tenant: { select: { name: true } } },
    });

    // Paiements confirmés du mois (revenus).
    const payments = await this.prisma.whatsappPlanPayment.findMany({
      where: { status: 'SUCCESSFUL', confirmedAt: { gte: start, lt: end } },
      select: { tenantId: true, amount: true, type: true },
    });
    const revenueByTenant = new Map<string, number>();
    const topupsByTenant = new Map<string, number>();
    for (const p of payments) {
      revenueByTenant.set(p.tenantId, (revenueByTenant.get(p.tenantId) ?? 0) + p.amount);
      if (p.type === 'TOPUP') {
        topupsByTenant.set(p.tenantId, (topupsByTenant.get(p.tenantId) ?? 0) + TOPUP_CREDITS);
      }
    }

    // Messages du mois par école et catégorie facturée.
    const messages = await this.prisma.whatsappLog.groupBy({
      by: ['tenantId', 'categoryBilled'],
      where: { provider: 'meta-cloud', status: 'DELIVERED', deliveredAt: { gte: start, lt: end } },
      _count: { _all: true },
    }).catch(() => []);

    // Crédits débités du mois (journal) — consommation réelle.
    const debits = await this.prisma.whatsappCreditLedger.groupBy({
      by: ['tenantId'],
      where: { type: 'debit', createdAt: { gte: start, lt: end } },
      _sum: { credits: true },
    }).catch(() => []);
    const consumedByTenant = new Map<string, number>();
    for (const d of debits) {
      consumedByTenant.set(d.tenantId, Number(d._sum.credits ?? 0));
    }

    // Quotas accordés (grants) du mois — crédits vendus.
    const grants = await this.prisma.whatsappCreditLedger.groupBy({
      by: ['tenantId'],
      where: { type: 'grant', createdAt: { gte: start, lt: end } },
      _sum: { credits: true },
    }).catch(() => []);
    const soldByTenant = new Map<string, number>();
    for (const g of grants) {
      soldByTenant.set(g.tenantId, Number(g._sum.credits ?? 0));
    }

    const rows: SchoolMarginRow[] = [];
    const tenantIds = new Set<string>([
      ...subs.map((s) => s.tenantId),
      ...revenueByTenant.keys(),
      ...consumedByTenant.keys(),
    ]);
    for (const tenantId of tenantIds) {
      const sub = subs.find((s) => s.tenantId === tenantId);
      const msgByCat: Record<string, number> = {};
      for (const m of messages as Array<{ tenantId: string; categoryBilled: string | null; _count: { _all: number } }>) {
        if (m.tenantId !== tenantId) continue;
        const cat = (m.categoryBilled || 'UTILITY').toUpperCase();
        msgByCat[cat] = (msgByCat[cat] ?? 0) + m._count._all;
      }
      const utility = msgByCat['UTILITY'] ?? 0;
      const marketing = msgByCat['MARKETING'] ?? 0;
      const other = msgByCat['AUTHENTICATION'] ?? 0;
      const totalMsgs = utility + marketing + other;
      // Coût Meta estimé : messages × tarif région × taux de change (CDC §8).
      const metaCostUsd =
        utility * (rateByCat['UTILITY'] ?? 0.004) +
        marketing * (rateByCat['MARKETING'] ?? 0.0225) +
        other * (rateByCat['AUTHENTICATION'] ?? 0.004);
      const metaCostXof = Math.round(metaCostUsd * usdToXof * 100) / 100;
      // Coût plancher basé sur le coût réel par crédit (pertes de collecte, CDC §3).
      const consumed = consumedByTenant.get(tenantId) ?? 0;
      const floorCostXof = Math.round(consumed * creditCostXof * 100) / 100;
      const effectiveCost = Math.max(metaCostXof, floorCostXof);
      const revenue = revenueByTenant.get(tenantId) ?? 0;
      const margin = Math.round((revenue - effectiveCost) * 100) / 100;
      const totalBilled = consumed || 1;
      const marketingCredits = marketing * 6 + utility;
      const reclassificationPct = totalMsgs > 0
        ? Math.round(((marketing * 6) / Math.max(1, marketingCredits)) * 10000) / 100
        : 0;

      rows.push({
        tenantId,
        tenantName: sub?.tenant?.name ?? tenantId,
        planName: sub?.plan?.name ?? '—',
        billingCycle: sub?.billingCycle ?? '—',
        subscriptionStatus: sub?.status ?? '—',
        creditsSold: soldByTenant.get(tenantId) ?? 0,
        topupsSold: topupsByTenant.get(tenantId) ?? 0,
        creditsConsumed: consumed,
        messagesUtility: utility,
        messagesMarketing: marketing,
        messagesOther: other,
        metaCostXof: effectiveCost,
        revenueXof: revenue,
        marginXof: margin,
        marginPct: revenue > 0 ? Math.round((margin / revenue) * 10000) / 100 : 0,
        marketingReclassificationPct: reclassificationPct,
        alert: reclassificationPct > 5
          ? `Taux de reclassement Marketing ${reclassificationPct} % > 5 % (CDC §8)`
          : null,
      });
    }
    rows.sort((a, b) => b.revenueXof - a.revenueXof);

    const totals = rows.reduce(
      (acc, r) => ({
        creditsSold: acc.creditsSold + r.creditsSold,
        topupsSold: acc.topupsSold + r.topupsSold,
        creditsConsumed: acc.creditsConsumed + r.creditsConsumed,
        messagesUtility: acc.messagesUtility + r.messagesUtility,
        messagesMarketing: acc.messagesMarketing + r.messagesMarketing,
        messagesOther: acc.messagesOther + r.messagesOther,
        metaCostXof: Math.round((acc.metaCostXof + r.metaCostXof) * 100) / 100,
        revenueXof: Math.round((acc.revenueXof + r.revenueXof) * 100) / 100,
        marginXof: Math.round((acc.marginXof + r.marginXof) * 100) / 100,
        marginPct: 0,
        marketingReclassificationPct: 0,
        alert: null,
      }),
      {
        creditsSold: 0, topupsSold: 0, creditsConsumed: 0, messagesUtility: 0,
        messagesMarketing: 0, messagesOther: 0, metaCostXof: 0, revenueXof: 0,
        marginXof: 0, marginPct: 0, marketingReclassificationPct: 0, alert: null as string | null,
      },
    );

    return { month: monthKey, rows, totals, config: { creditCostXof, usdToXof, metaDailyLimit: config?.metaDailyLimit ?? 250 } };
  }

  /** Export CSV (CDC §8) — BOM UTF-8 pour Excel. */
  async exportCsv(month?: string): Promise<string> {
    const data = await this.getMargins(month);
    const header = [
      'Mois', 'École', 'Plan', 'Cycle', 'Statut', 'Crédits vendus', 'Recharges (crédits)',
      'Crédits consommés', 'Messages Utility', 'Messages Marketing', 'Messages autres',
      'Coût Meta estimé (FCFA)', 'Revenu (FCFA)', 'Marge (FCFA)', 'Marge (%)', 'Reclassement Marketing (%)', 'Alerte',
    ].join(';');
    const lines = data.rows.map((r) =>
      [
        data.month, r.tenantName, r.planName, r.billingCycle, r.subscriptionStatus,
        r.creditsSold, r.topupsSold, r.creditsConsumed, r.messagesUtility,
        r.messagesMarketing, r.messagesOther, r.metaCostXof, r.revenueXof,
        r.marginXof, r.marginPct, r.marketingReclassificationPct, r.alert ?? '',
      ].join(';'),
    );
    return '\uFEFF' + [header, ...lines].join('\n');
  }
}

const TOPUP_CREDITS = 500; // recharge CDC §3
