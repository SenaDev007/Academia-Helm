'use client';

/**
 * ============================================================================
 * Page /platform/whatsapp-margins — Marge WhatsApp par école (CDC YEHI OR Tech §8)
 * ============================================================================
 *
 * Tableau de bord INTERNE YEHI OR Tech (données de coût et de marge — jamais
 * exposées aux écoles ni au site public, CDC §16.4) :
 *   - crédits vendus / consommés par école et par mois ;
 *   - nombre de messages par catégorie (Utility, Marketing) ;
 *   - coût Meta estimé (tarifs `whatsapp_rates` × taux de change, ou coût réel
 *     par crédit de `whatsapp_config`) ;
 *   - revenu encaissé (paiements confirmés — espèces/OTP depuis le lot 225) ;
 *   - marge brute par école et au total ;
 *   - alerte quand le taux de reclassement en Marketing dépasse 5 % ;
 *   - export CSV.
 * ============================================================================
 */

import { useState, useMemo } from 'react';
import { Loader2, RefreshCw, Download, AlertTriangle } from 'lucide-react';
// ⭐ Logo WhatsApp officiel (SVG inline) — page Marges WhatsApp
import { WhatsAppIcon } from '@/components/finance/OfficialIcons';
import { usePlatformData } from '@/hooks/usePlatformData';

interface MarginRow {
  tenantId: string;
  tenantName: string;
  planName: string;
  billingCycle: string;
  subscriptionStatus: string;
  creditsSold: number;
  topupsSold: number;
  creditsConsumed: number;
  messagesUtility: number;
  messagesMarketing: number;
  messagesOther: number;
  metaCostXof: number;
  revenueXof: number;
  marginXof: number;
  marginPct: number;
  marketingReclassificationPct: number;
  alert: string | null;
}

interface MarginsPayload {
  month: string;
  rows: MarginRow[];
  totals: Omit<MarginRow, 'tenantId' | 'tenantName' | 'planName' | 'billingCycle' | 'subscriptionStatus'>;
  config: { creditCostXof: number; usdToXof: number; metaDailyLimit: number };
}

const fmtXof = (n: number) => `${Math.round(Number(n || 0)).toLocaleString('fr-FR')} FCFA`;

export default function WhatsappMarginsPage() {
  const [month, setMonth] = useState(() => new Date().toISOString().slice(0, 7));
  const { data, loading, error, refetch } = usePlatformData<MarginsPayload>(`/whatsapp-margins?month=${month}`);

  const rows = useMemo(() => data?.rows ?? [], [data]);
  const totals = data?.totals;

  const downloadCsv = async () => {
    try {
      const res = await fetch(`/api/platform/whatsapp-margins/export?month=${month}`, { credentials: 'include' });
      const payload = await res.json();
      const blob = new Blob([payload.csv ?? ''], { type: 'text/csv;charset=utf-8' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `marges-whatsapp-${month}.csv`;
      a.click();
      URL.revokeObjectURL(url);
    } catch {
      /* export indisponible */
    }
  };

  return (
    <div className="p-6 space-y-4 max-w-7xl mx-auto">
      {/* ─── En-tête ─── */}
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold text-slate-900 flex items-center gap-2">
            <WhatsAppIcon className="w-5 h-5" /> Marges WhatsApp — données internes YEHI OR Tech
          </h1>
          <p className="text-sm text-slate-500 mt-1">
            Coût Meta estimé, revenus confirmés (espèces + OTP) et marge brute par école. Jamais exposé aux écoles ni au site public (CDC §16.4).
          </p>
        </div>
        <div className="flex items-center gap-2">
          <input
            type="month"
            value={month}
            onChange={(e) => setMonth(e.target.value || new Date().toISOString().slice(0, 7))}
            className="border border-slate-300 rounded-lg px-3 py-1.5 text-sm"
          />
          <button
            onClick={refetch}
            className="border border-slate-300 rounded-lg px-3 py-1.5 text-sm hover:bg-slate-50 flex items-center gap-1.5"
          >
            <RefreshCw className={loading ? 'w-4 h-4 animate-spin' : 'w-4 h-4'} /> Actualiser
          </button>
          <button
            onClick={downloadCsv}
            className="bg-slate-900 text-white rounded-lg px-3 py-1.5 text-sm hover:bg-slate-800 flex items-center gap-1.5"
          >
            <Download className="w-4 h-4" /> Export CSV
          </button>
        </div>
      </div>

      {error && (
        <div className="bg-red-50 border border-red-200 text-red-800 rounded-lg p-3 text-sm">{error}</div>
      )}

      {/* ─── Totaux du mois ─── */}
      {totals && (
        <div className="grid grid-cols-2 md:grid-cols-5 gap-3">
          {[
            { label: 'Revenu encaissé', value: fmtXof(totals.revenueXof), cls: 'text-emerald-700' },
            { label: 'Coût Meta estimé', value: fmtXof(totals.metaCostXof), cls: 'text-amber-700' },
            { label: 'Marge brute', value: fmtXof(totals.marginXof), cls: 'text-sky-700' },
            { label: 'Crédits consommés', value: totals.creditsConsumed.toLocaleString('fr-FR'), cls: 'text-slate-800' },
            {
              label: 'Messages (Utility / Marketing)',
              value: `${totals.messagesUtility} / ${totals.messagesMarketing}`,
              cls: 'text-slate-800',
            },
          ].map((c) => (
            <div key={c.label} className="bg-white border border-slate-200 rounded-xl p-4">
              <p className="text-xs text-slate-500">{c.label}</p>
              <p className={`text-lg font-bold mt-1 ${c.cls}`}>{c.value}</p>
            </div>
          ))}
        </div>
      )}

      {data?.config && (
        <p className="text-xs text-slate-500">
          Paramètres de calcul (base de données, réglables sans redéploiement) : coût réel par crédit {data.config.creditCostXof} FCFA · taux USD→FCFA {data.config.usdToXof} · limite de messagerie Meta {data.config.metaDailyLimit} parents/24 h.
        </p>
      )}

      {/* ─── Tableau par école ─── */}
      <div className="bg-white border border-slate-200 rounded-xl overflow-hidden">
        {loading ? (
          <div className="flex items-center justify-center py-12 text-slate-500">
            <Loader2 className="w-5 h-5 animate-spin mr-2" /> Chargement…
          </div>
        ) : rows.length === 0 ? (
          <div className="text-center py-12 text-slate-500 text-sm">
            Aucune souscription WhatsApp ni consommation sur ce mois.
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead className="bg-slate-50">
                <tr className="text-left text-slate-600">
                  <th className="py-2.5 px-3 font-semibold">École</th>
                  <th className="py-2.5 px-3 font-semibold">Plan</th>
                  <th className="py-2.5 px-3 font-semibold">Statut</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Crédits vendus</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Recharges</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Consommés</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Msg U / M</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Coût Meta</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Revenu</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Marge</th>
                  <th className="py-2.5 px-3 font-semibold">Alerte</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.tenantId} className="border-t border-slate-100 hover:bg-slate-50/60">
                    <td className="py-2 px-3 font-medium text-slate-900">{r.tenantName}</td>
                    <td className="py-2 px-3">{r.planName}{r.billingCycle === 'ANNUAL' ? ' (annuel)' : ''}</td>
                    <td className="py-2 px-3">
                      <span className={`text-[10px] font-semibold px-2 py-0.5 rounded-full ${
                        r.subscriptionStatus === 'ACTIVE' ? 'bg-emerald-50 text-emerald-700'
                        : r.subscriptionStatus === 'QUOTA_REACHED' ? 'bg-amber-50 text-amber-700'
                        : r.subscriptionStatus === 'EXPIRED' ? 'bg-rose-50 text-rose-700'
                        : 'bg-slate-100 text-slate-600'
                      }`}>{r.subscriptionStatus}</span>
                    </td>
                    <td className="py-2 px-3 text-right">{r.creditsSold.toLocaleString('fr-FR')}</td>
                    <td className="py-2 px-3 text-right">{r.topupsSold.toLocaleString('fr-FR')}</td>
                    <td className="py-2 px-3 text-right">{r.creditsConsumed.toLocaleString('fr-FR')}</td>
                    <td className="py-2 px-3 text-right">{r.messagesUtility} / {r.messagesMarketing}</td>
                    <td className="py-2 px-3 text-right text-amber-700">{fmtXof(r.metaCostXof)}</td>
                    <td className="py-2 px-3 text-right text-emerald-700 font-semibold">{fmtXof(r.revenueXof)}</td>
                    <td className={`py-2 px-3 text-right font-bold ${r.marginXof >= 0 ? 'text-sky-700' : 'text-rose-600'}`}>
                      {fmtXof(r.marginXof)} <span className="text-[10px] font-medium">({r.marginPct} %)</span>
                    </td>
                    <td className="py-2 px-3">
                      {r.alert ? (
                        <span className="text-amber-700 flex items-center gap-1" title={r.alert}>
                          <AlertTriangle className="w-3.5 h-3.5" /> {r.marketingReclassificationPct} %
                        </span>
                      ) : '—'}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
}
