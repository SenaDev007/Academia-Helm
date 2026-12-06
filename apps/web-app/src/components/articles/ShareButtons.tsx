'use client';

import { useEffect, useMemo, useState } from 'react';
// ⭐ Logo WhatsApp officiel — source unique : components/finance/OfficialIcons
import { WhatsAppIcon } from '@/components/finance/OfficialIcons';

interface ShareButtonsProps {
  url: string;
  title: string;
}

function IconFacebook(props: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className={props.className} fill="currentColor">
      <path d="M22 12.06C22 6.51 17.52 2 12 2S2 6.51 2 12.06c0 5 3.66 9.14 8.44 9.94v-7.03H7.9V12.06h2.54V9.85c0-2.52 1.49-3.91 3.77-3.91 1.09 0 2.24.2 2.24.2v2.47h-1.26c-1.24 0-1.63.78-1.63 1.57v1.88h2.78l-.44 2.91h-2.34V22c4.78-.8 8.44-4.94 8.44-9.94Z" />
    </svg>
  );
}

function IconLinkedIn(props: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className={props.className} fill="currentColor">
      <path d="M20.45 20.45h-3.55v-5.56c0-1.33-.03-3.04-1.85-3.04-1.85 0-2.13 1.45-2.13 2.95v5.65H9.37V9h3.4v1.56h.05c.47-.9 1.62-1.85 3.34-1.85 3.57 0 4.23 2.35 4.23 5.41v6.33ZM5.34 7.43a2.06 2.06 0 1 1 0-4.12 2.06 2.06 0 0 1 0 4.12ZM7.12 20.45H3.56V9h3.56v11.45Z" />
    </svg>
  );
}

// ⭐ Logo WhatsApp officiel (via la source unique OfficialIcons) — couleur du parent
function IconWhatsApp(props: { className?: string }) {
  return <WhatsAppIcon className={props.className} fill="currentColor" />;
}

function IconX(props: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className={props.className} fill="currentColor">
      <path d="M18.9 2H22l-6.77 7.73L23.2 22h-6.3l-4.94-6.38L6.4 22H2.99l7.24-8.27L.8 2h6.46l4.46 5.76L18.9 2Zm-1.1 18h1.72L6.33 3.91H4.48L17.8 20Z" />
    </svg>
  );
}

function IconCopy(props: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className={props.className} fill="currentColor">
      <path d="M8 7a3 3 0 0 1 3-3h7a3 3 0 0 1 3 3v7a3 3 0 0 1-3 3h-1v-2h1a1 1 0 0 0 1-1V7a1 1 0 0 0-1-1h-7a1 1 0 0 0-1 1V8H8V7Z" />
      <path d="M4 10a3 3 0 0 1 3-3h7a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H7a3 3 0 0 1-3-3V10Zm3-1a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h7a1 1 0 0 0 1-1V10a1 1 0 0 0-1-1H7Z" />
    </svg>
  );
}

export function ShareButtons({ url, title }: ShareButtonsProps) {
  const encodedUrl = encodeURIComponent(url);
  const encodedTitle = encodeURIComponent(title);

  const shares = useMemo(
    () => [
      {
        name: 'Facebook',
        href: `https://www.facebook.com/sharer/sharer.php?u=${encodedUrl}`,
        brandClass: 'text-[#1877F2]',
        Icon: IconFacebook,
      },
      {
        name: 'LinkedIn',
        href: `https://www.linkedin.com/sharing/share-offsite/?url=${encodedUrl}`,
        brandClass: 'text-[#0A66C2]',
        Icon: IconLinkedIn,
      },
      {
        name: 'WhatsApp',
        href: `https://wa.me/?text=${encodedTitle}%20${encodedUrl}`,
        brandClass: 'text-[#25D366]',
        Icon: IconWhatsApp,
      },
      {
        name: 'X',
        href: `https://twitter.com/intent/tweet?text=${encodedTitle}&url=${encodedUrl}`,
        brandClass: 'text-slate-900',
        Icon: IconX,
      },
    ],
    [encodedTitle, encodedUrl],
  );

  const [copied, setCopied] = useState(false);
  useEffect(() => {
    if (!copied) return;
    const t = setTimeout(() => setCopied(false), 1600);
    return () => clearTimeout(t);
  }, [copied]);

  const copyLink = async () => {
    try {
      await navigator.clipboard.writeText(url);
      setCopied(true);
    } catch {
      setCopied(false);
    }
  };

  return (
    <div className="mt-10 border-t border-slate-100 pt-8">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <p className="text-sm font-semibold text-slate-700">Partager cet article</p>
        <div className="flex flex-wrap items-center gap-2">
          {shares.map((s) => (
            <a
              key={s.name}
              href={s.href}
              target="_blank"
              rel="noopener noreferrer"
              aria-label={`Partager sur ${s.name}`}
              title={`Partager sur ${s.name}`}
              className="group inline-flex h-10 w-10 items-center justify-center rounded-xl border border-slate-200 bg-white shadow-sm transition hover:-translate-y-0.5 hover:border-slate-300 hover:shadow"
            >
              <s.Icon className={`h-5 w-5 ${s.brandClass} transition group-hover:opacity-90`} />
            </a>
          ))}

          <button
            type="button"
            onClick={copyLink}
            aria-label="Copier le lien"
            title="Copier le lien"
            className="group inline-flex h-10 items-center justify-center gap-2 rounded-xl border border-slate-200 bg-white px-3 text-sm font-semibold text-slate-700 shadow-sm transition hover:-translate-y-0.5 hover:border-slate-300 hover:shadow"
          >
            <IconCopy className="h-5 w-5 text-slate-600" />
            <span className="hidden sm:inline">{copied ? 'Copié' : 'Copier'}</span>
          </button>
        </div>
      </div>
    </div>
  );
}

