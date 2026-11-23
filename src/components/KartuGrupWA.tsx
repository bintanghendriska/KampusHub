/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { useEffect, useState } from 'react';
import { Check, Copy, MessageCircle } from 'lucide-react';
import { GrupEvent } from '../types';
import { grupService } from '../services/grupService';
import { salinTeks } from '../lib/share';

/**
 * Ajakan bergabung ke grup WhatsApp event, untuk peserta yang sudah punya
 * kursi. Tidak perlu memeriksa hak akses sendiri: policy "baca grup bagi
 * pemegang kursi" (21_grup_event.sql) membuat yang tidak berhak menerima null,
 * jadi kartunya tidak muncul.
 *
 * Dua tombol dengan alasan masing-masing: membuka WhatsApp langsung untuk yang
 * memegang HP, dan menyalin tautan untuk yang membuka dari laptop, karena di
 * sana aplikasi WhatsApp belum tentu terpasang.
 */
export function KartuGrupWA({ eventId }: { eventId: string }) {
  const [grup, setGrup] = useState<GrupEvent | null>(null);
  const [tersalin, setTersalin] = useState(false);

  useEffect(() => {
    let batal = false;
    grupService.untukEvent(eventId).then(hasil => {
      if (!batal) setGrup(hasil);
    });
    return () => { batal = true; };
  }, [eventId]);

  useEffect(() => {
    if (!tersalin) return;
    const jeda = setTimeout(() => setTersalin(false), 2000);
    return () => clearTimeout(jeda);
  }, [tersalin]);

  if (!grup) return null;

  const salin = async () => {
    if (await salinTeks(grup.tautan)) setTersalin(true);
  };

  return (
    <section
      aria-label="Grup WhatsApp event"
      className="rounded-lg border-2 border-ink bg-daun/15 p-4 text-left"
    >
      <p className="eyebrow mb-1">Kabar tercepat dari panitia</p>
      <p className="flex items-center gap-2 font-bold text-ink">
        <MessageCircle size={18} aria-hidden="true" />
        Grup WhatsApp peserta
      </p>
      {grup.catatan && <p className="mt-1 text-sm text-ink/80">{grup.catatan}</p>}

      <div className="mt-3 flex flex-wrap gap-2">
        <a
          href={grup.tautan}
          target="_blank"
          rel="noopener noreferrer"
          className="inline-flex min-h-11 flex-1 items-center justify-center gap-2 rounded-lg border-2 border-ink bg-daun px-4 font-bold text-ink shadow-sticker active:translate-x-0.5 active:translate-y-0.5 active:shadow-none"
        >
          <MessageCircle size={16} aria-hidden="true" />
          Gabung Grup
        </a>
        <button
          type="button"
          onClick={salin}
          className="inline-flex min-h-11 items-center justify-center gap-2 rounded-lg border-2 border-ink bg-white px-4 font-bold text-ink shadow-sticker active:translate-x-0.5 active:translate-y-0.5 active:shadow-none"
        >
          {tersalin ? <Check size={16} aria-hidden="true" /> : <Copy size={16} aria-hidden="true" />}
          {tersalin ? 'Tersalin' : 'Salin'}
        </button>
      </div>

      <p className="mt-2 text-xs text-ink/60" role="status">
        {tersalin
          ? 'Tautan grup sudah disalin, tinggal ditempel di WhatsApp.'
          : 'Tautan ini hanya untuk peserta terdaftar. Mohon tidak disebarkan.'}
      </p>
    </section>
  );
}
