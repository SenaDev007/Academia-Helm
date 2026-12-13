/**
 * ============================================================================
 * SAFE RELOAD — Rechargement de page au « moment sûr » uniquement
 * ============================================================================
 *
 * Problème (retour promoteur 2026-12) : après un déploiement, il fallait
 * Ctrl+Shift+R pour voir les nouvelles fonctionnalités tant que l'onglet
 * restait ouvert. Un rechargement AVEUGLE à intervalle fixe serait pire :
 * il détruirait les formulaires en cours.
 *
 * Solution : un rechargement ne s'exécute que dans une fenêtre SÛRE :
 *   1. l'onglet est caché (l'utilisateur est ailleurs → rechargement
 *      invisible, tout est neuf à son retour) ;
 *   2. OU l'utilisateur est inactif depuis ≥ 90 s ET :
 *        - aucun champ texte non vide n'a le focus (un brouillon en cours
 *          de saisie n'est JAMAIS interrompu),
 *        - aucune modale ouverte (un formulaire en dialog n'est pas tué).
 *
 * Pendant l'attente, un toast discret en bas à droite informe :
 * « Nouvelle version disponible — mise à jour automatique à la prochaine
 * pause » + bouton « Mettre à jour maintenant » (rechargement immédiat).
 * Filet : si aucun moment sûr ne survient, rechargement forcé après
 * FORCE_AFTER_MS (toast visible, aucune surprise).
 *
 * Garde-fous :
 *   - anti-boucle sessionStorage (cooldown 60 s entre rechargements auto) ;
 *   - anti-boucle localStorage (max 2 rechargements AUTO pour un même build
 *     cible sur 10 min — au-delà, seul le toast propose l'action manuelle) ;
 *   - avant le rechargement, SKIP_WAITING est envoyé au Service Worker en
 *     attente → la page rechargée démarre d'emblée sur le SW neuf.
 *
 * Module VANILLA (aucune dépendance React) : appelable depuis n'importe quel
 * composant client, y compris les registraires SW (OfflineSWRegister).
 * ============================================================================
 */

/** Inactivité (aucune interaction) considérée comme « utilisateur absent ». */
const IDLE_THRESHOLD_MS = 90_000;
/** Fréquence de re-vérification de la fenêtre sûre pendant l'attente. */
const SAFE_CHECK_INTERVAL_MS = 10_000;
/** Filet : rechargement forcé après ce délai d'attente (toast visible). */
const FORCE_AFTER_MS = 10 * 60_000;
/** Cooldown anti-boucle sessionStorage entre deux rechargements auto. */
const RELOAD_COOLDOWN_MS = 60_000;
/** Anti-boucle localStorage : max N rechargements auto par build cible. */
const MAX_AUTO_RELOADS_PER_TARGET = 2;
const TARGET_WINDOW_MS = 10 * 60_000;
const SESSION_COOLDOWN_KEY = 'ah_safe_reload_at';
const TARGET_COUNTER_KEY = 'ah_safe_reload_targets';
/** Après un refus utilisateur (fermeture du toast), ne pas re-afficher pour ce build. */
const TOAST_DISMISS_TTL_MS = 30 * 60_000;

// ─── Suivi d'activité utilisateur (listeners passifs, enregistrés une fois) ─
let lastActivityAt = 0;
let activityListenersBound = false;

const ACTIVITY_EVENTS: (keyof WindowEventMap)[] = [
  'pointerdown',
  'pointermove',
  'keydown',
  'wheel',
  'touchstart',
  'scroll',
];

function bindActivityListeners(): void {
  if (activityListenersBound || typeof window === 'undefined') return;
  activityListenersBound = true;
  lastActivityAt = Date.now();
  for (const type of ACTIVITY_EVENTS) {
    window.addEventListener(
      type,
      () => {
        lastActivityAt = Date.now();
      },
      { passive: true, capture: true },
    );
  }
}

function isUserIdle(): boolean {
  return Date.now() - lastActivityAt >= IDLE_THRESHOLD_MS;
}

/** Un champ texte NON VIDE a le focus → brouillon en cours, jamais interrompu. */
function editableWithTextHasFocus(): boolean {
  try {
    const el = document.activeElement as HTMLElement | null;
    if (!el) return false;
    const tag = el.tagName;
    const isEditable =
      tag === 'TEXTAREA' ||
      (tag === 'INPUT' &&
        !['button', 'checkbox', 'radio', 'submit', 'reset', 'file', 'range', 'color'].includes(
          (el as HTMLInputElement).type?.toLowerCase(),
        )) ||
      el.isContentEditable;
    if (!isEditable) return false;
    const value =
      (el as HTMLInputElement | HTMLTextAreaElement).value ?? el.textContent ?? '';
    return value.trim().length > 0;
  } catch {
    return false;
  }
}

/** Une modale (Radix / aria-modal) est ouverte → on ne coupe pas le travail. */
function isDialogOpen(): boolean {
  try {
    return !!document.querySelector(
      '[role="dialog"][data-state="open"], [aria-modal="true"]',
    );
  } catch {
    return false;
  }
}

/** Fenêtre sûre : onglet caché OU utilisateur absent (inactif, sans brouillon
 *  focusé ni modale). */
function isSafeWindow(): boolean {
  try {
    if (document.hidden) return true;
    if (!isUserIdle()) return false;
    if (editableWithTextHasFocus()) return false;
    if (isDialogOpen()) return false;
    return true;
  } catch {
    return false;
  }
}

// ─── Garde-fous anti-boucle ─────────────────────────────────────────────────

function isWithinSessionCooldown(): boolean {
  try {
    const ts = sessionStorage.getItem(SESSION_COOLDOWN_KEY);
    return !!ts && Date.now() - parseInt(ts, 10) < RELOAD_COOLDOWN_MS;
  } catch {
    return false;
  }
}

function markSessionReload(): void {
  try {
    sessionStorage.setItem(SESSION_COOLDOWN_KEY, Date.now().toString());
  } catch {
    /* non-bloquant */
  }
}

interface TargetCounter {
  count: number;
  lastAt: number;
}

function readTargetCounter(target: string): TargetCounter | null {
  try {
    const raw = localStorage.getItem(TARGET_COUNTER_KEY);
    if (!raw) return null;
    const map = JSON.parse(raw) as Record<string, TargetCounter>;
    const entry = map[target];
    if (!entry) return null;
    if (Date.now() - entry.lastAt > TARGET_WINDOW_MS) return null;
    return entry;
  } catch {
    return null;
  }
}

function recordTargetReload(target: string): void {
  try {
    const raw = localStorage.getItem(TARGET_COUNTER_KEY);
    const map = (raw ? JSON.parse(raw) : {}) as Record<string, TargetCounter>;
    const prev = readTargetCounter(target);
    map[target] = {
      count: (prev?.count ?? 0) + 1,
      lastAt: Date.now(),
    };
    // Nettoyage des anciennes entrées (> fenêtre 10 min).
    for (const key of Object.keys(map)) {
      if (Date.now() - map[key].lastAt > TARGET_WINDOW_MS) delete map[key];
    }
    localStorage.setItem(TARGET_COUNTER_KEY, JSON.stringify(map));
  } catch {
    /* non-bloquant */
  }
}

// ─── Toast de marque (vanilla DOM) ──────────────────────────────────────────

const TOAST_ID = 'ah-version-toast';

function dismissedFor(target: string): boolean {
  try {
    const raw = sessionStorage.getItem(`ah_toast_dismissed_${target}`);
    if (!raw) return false;
    return Date.now() - parseInt(raw, 10) < TOAST_DISMISS_TTL_MS;
  } catch {
    return false;
  }
}

function markToastDismissed(target: string): void {
  try {
    sessionStorage.setItem(`ah_toast_dismissed_${target}`, Date.now().toString());
  } catch {
    /* non-bloquant */
  }
}

function showVersionToast(target: string): void {
  if (typeof document === 'undefined' || dismissedFor(target)) return;
  if (document.getElementById(TOAST_ID)) return; // déjà affiché

  const toast = document.createElement('div');
  toast.id = TOAST_ID;
  toast.setAttribute('role', 'status');
  toast.setAttribute('aria-live', 'polite');
  toast.style.cssText = [
    'position:fixed',
    'bottom:16px',
    'right:16px',
    'max-width:340px',
    'width:calc(100vw - 32px)',
    'z-index:2147483000',
    'background:#0b2f73',
    'color:#ffffff',
    'border:1px solid rgba(245,179,53,0.45)',
    'border-radius:14px',
    'padding:14px 16px',
    'box-shadow:0 16px 48px -12px rgba(7,29,73,0.65)',
    'font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif',
    'font-size:13px',
    'line-height:1.45',
    'display:flex',
    'flex-direction:column',
    'gap:10px',
    'animation:ahVersionToastIn .35s ease-out',
  ].join(';');

  // Animation d'entrée (injectée une seule fois).
  if (!document.getElementById('ah-version-toast-style')) {
    const style = document.createElement('style');
    style.id = 'ah-version-toast-style';
    style.textContent =
      '@keyframes ahVersionToastIn{from{opacity:0;transform:translateY(12px)}to{opacity:1;transform:translateY(0)}}';
    document.head.appendChild(style);
  }

  const header = document.createElement('div');
  header.style.cssText = 'display:flex;align-items:flex-start;gap:8px;';

  const title = document.createElement('div');
  title.style.cssText = 'flex:1;font-weight:700;color:#ffd166;';
  title.textContent = 'Nouvelle version disponible';

  const closeBtn = document.createElement('button');
  closeBtn.type = 'button';
  closeBtn.setAttribute('aria-label', 'Fermer');
  closeBtn.style.cssText =
    'background:none;border:0;color:rgba(255,255,255,0.65);font-size:16px;line-height:1;cursor:pointer;padding:0 2px;';
  closeBtn.textContent = '×';
  closeBtn.addEventListener('click', () => {
    markToastDismissed(target);
    toast.remove();
  });

  header.appendChild(title);
  header.appendChild(closeBtn);

  const body = document.createElement('div');
  body.style.cssText = 'color:rgba(255,255,255,0.85);';
  body.textContent =
    'L\u2019application sera mise à jour automatiquement à votre prochaine pause — votre travail en cours est préservé.';

  const actions = document.createElement('div');
  actions.style.cssText = 'display:flex;justify-content:flex-end;';

  const updateBtn = document.createElement('button');
  updateBtn.type = 'button';
  updateBtn.style.cssText = [
    'background:#f5b335',
    'color:#0b2f73',
    'font-weight:700',
    'border:0',
    'border-radius:9999px',
    'padding:7px 14px',
    'font-size:12px',
    'cursor:pointer',
  ].join(';');
  updateBtn.textContent = 'Mettre à jour maintenant';
  updateBtn.addEventListener('click', () => {
    executeReload(target, true);
  });

  actions.appendChild(updateBtn);
  toast.appendChild(header);
  toast.appendChild(body);
  toast.appendChild(actions);
  document.body.appendChild(toast);
}

function hideVersionToast(): void {
  try {
    document.getElementById(TOAST_ID)?.remove();
  } catch {
    /* non-bloquant */
  }
}

// ─── Exécution du rechargement ──────────────────────────────────────────────

let reloadExecutedFor = '';

function executeReload(target: string, userInitiated: boolean): void {
  if (reloadExecutedFor === target) return;
  reloadExecutedFor = target;
  if (!userInitiated) {
    markSessionReload();
    recordTargetReload(target);
  }
  hideVersionToast();
  // Laisser passer le SKIP_WAITING éventuel au Service Worker en attente,
  // puis recharger — la page suivante démarre sur le nouveau build ET le
  // nouveau SW (pas de double rattrapage).
  try {
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.ready
        .then((reg) => {
          reg.waiting?.postMessage({ type: 'SKIP_WAITING' });
        })
        .catch(() => {});
    }
  } catch {
    /* non-bloquant */
  }
  setTimeout(() => {
    try {
      window.location.reload();
    } catch {
      /* non-bloquant */
    }
  }, 250);
}

// ─── API publique ───────────────────────────────────────────────────────────

let pendingSince: number | null = null;
let pendingTarget = '';
let pendingCheckInterval: ReturnType<typeof setInterval> | null = null;

function stopPendingWatcher(): void {
  if (pendingCheckInterval) {
    clearInterval(pendingCheckInterval);
    pendingCheckInterval = null;
  }
  pendingSince = null;
  pendingTarget = '';
}

/**
 * Demande un rechargement qui ne s'exécutera qu'au moment sûr.
 * Idempotent : un appel pendant un rechargement en attente est ignoré.
 *
 * @param reason   Libellé de diagnostic (ex. 'new-build', 'sw-controller-change')
 * @param target   Identifiant du build cible (anti-boucle) — libre sinon
 * @param options.forceNow  Rechargement immédiat (action utilisateur explicite)
 */
export function requestSafeReload(
  reason: string,
  target = reason,
  options: { forceNow?: boolean } = {},
): void {
  if (typeof window === 'undefined') return;

  if (options.forceNow) {
    executeReload(target, true);
    return;
  }

  // Déjà en attente pour cette même cible → rien de plus à faire.
  if (pendingSince !== null && pendingTarget === target) return;

  // Anti-boucle : ce build cible a déjà provoqué 2 rechargements auto récents
  // (déploiement bancal / cache pervers) → toast seul, plus d'auto-reload.
  const counter = readTargetCounter(target);
  if (counter && counter.count >= MAX_AUTO_RELOADS_PER_TARGET) {
    console.warn(
      `[SafeReload] ${reason} : rechargement auto suspendu pour ${target} ` +
        `(${counter.count} tentatives récentes) — toast conservé`,
    );
    showVersionToast(target);
    return;
  }

  // Cooldown session (une guérison SW vient peut-être de recharger).
  if (isWithinSessionCooldown()) {
    console.info(`[SafeReload] ${reason} : cooldown actif — ignoré`);
    return;
  }

  bindActivityListeners();
  showVersionToast(target);

  // Fenêtre déjà sûre → recharger tout de suite (invisible ou utilisateur absent).
  if (isSafeWindow()) {
    executeReload(target, false);
    return;
  }

  if (pendingSince !== null) return; // une autre cible attend déjà — elle passera
  pendingSince = Date.now();
  pendingTarget = target;
  console.info(`[SafeReload] ${reason} : rechargement planifié au prochain moment sûr`);

  const since = Date.now();
  pendingCheckInterval = setInterval(() => {
    // Filet : aucun moment sûr depuis FORCE_AFTER_MS → on applique quand
    // même (toast affiché depuis 10 min, aucun travail ne peut « couler »).
    if (Date.now() - since >= FORCE_AFTER_MS) {
      stopPendingWatcher();
      executeReload(target, false);
      return;
    }
    if (isSafeWindow()) {
      stopPendingWatcher();
      executeReload(target, false);
    }
  }, SAFE_CHECK_INTERVAL_MS);
}

/** Test utilitaire (utilisateurs des événements de debug). */
export function isAutoRefreshSafeWindow(): boolean {
  return isSafeWindow();
}

/**
 * Annule un rechargement en attente pour la cible donnée (ex. déploiement
 * annulé/rollback : /api/build-info redevient cohérent avec l'onglet).
 * N'annule PAS les autres cibles (ex. 'sw-controller-change' venu du SW) ni
 * un rechargement déjà en cours d'exécution. Le toast associé est retiré.
 */
export function cancelSafeReload(target: string): void {
  if (typeof window === 'undefined') return;
  if (pendingSince === null || pendingTarget !== target) return;
  stopPendingWatcher();
  hideVersionToast();
  console.info(`[SafeReload] rechargement en attente annulé pour ${target}`);
}
