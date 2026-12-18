/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { useEffect, useRef, useState } from 'react';
import { Link, useParams, useSearchParams } from 'react-router-dom';
import { AlertCircle, LogOut } from 'lucide-react';
import { rsvpService } from '../services/rsvpService';
import { jamWib } from '../lib/check-in';
import { usePageTitle } from '../lib/usePageTitle';
import { HasilCheckIn } from '../types';

/**
 * Tujuan QR di Layar Check-out. Peserta yang memindainya dengan kamera ponsel
 * mendarat di sini, dan check-out langsung dicatat atas akunnya.
 */
export function CheckOutMandiri() {
  const { eventId } = useParams<{ eventId: string }>();
  const [params] = useSearchParams();
  const token = params.get('t') ?? '';
  usePageTitle('Check-out');
  const [hasil, setHasil] = useState<HasilCheckIn | null>(null);
  const [galat, setGalat] = useState('');
  // StrictMode menjalankan efek dua kali; check-out cukup dikirim sekali.
  const terkirim = useRef(false);

  useEffect(() => {
    if (!eventId || terkirim.current) return;
    terkirim.current = true;
    rsvpService.checkOutMandiri(eventId, token)
      .then(setHasil)
      .catch(err => setGalat(err instanceof Error ? err.message : 'Check-out gagal. Pindai lagi QR di layar.'));
  }, [eventId, token]);

  return (
    <div className="mx-auto max-w-md py-10">
      <div className="mading-card space-y-4 p-6 text-center" role="status" aria-live="polite">
        {!hasil && !galat && (
          <div className="mx-auto h-8 w-8 animate-spin rounded-full border-4 border-ink border-t-transparent" />
        )}
        {hasil && (
          <>
            {/* Biru, warna khusus check-out; check-in memakai hijau. */}
            <div className="mx-auto flex h-16 w-16 items-center justify-center rounded-xl border-2 border-ink bg-pulpen text-white shadow-sticker">
              <LogOut size={32} aria-hidden="true" />
            </div>
            <h2 className="editorial-title text-3xl text-ink">
              {hasil.ulang ? 'Sudah check-out' : 'Check-out berhasil'}
            </h2>
            {hasil.peserta.checkedOutAt && (
              <p className="text-ink/80">Tercatat pukul {jamWib(hasil.peserta.checkedOutAt)} WIB. Terima kasih sudah hadir sampai akhir.</p>
            )}
          </>
        )}
        {galat && (
          <>
            <AlertCircle size={48} className="mx-auto text-ink" aria-hidden="true" />
            <h2 className="editorial-title text-3xl text-ink">Check-out gagal</h2>
            <p className="text-ink/80">{galat}</p>
          </>
        )}
        <Link to="/my-rsvps" className="inline-block font-bold text-ink underline">Lihat tiket saya</Link>
      </div>
    </div>
  );
}
