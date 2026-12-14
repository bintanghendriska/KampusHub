/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { useEffect, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { QRCodeSVG } from 'qrcode.react';
import { useAuth } from '../contexts/AuthContext';
import { eventService } from '../services/eventService';
import { rsvpService } from '../services/rsvpService';
import { petugasService } from '../services/petugasService';
import { aksesEvent } from '../lib/petugas';
import { jendelaCheckOut, statusJendelaCheckOut } from '../lib/check-in';
import { usePageTitle } from '../lib/usePageTitle';
import { Event } from '../types';
import { Button } from '../components/ui/Button';

/**
 * QR check-out untuk ditampilkan di TV atau proyektor. Peserta memindainya
 * dengan kamera ponsel, lalu halaman /checkout mencatat check-out mereka.
 * Isi QR berganti tiap 30 detik (lihat layar_check_out di 25_check_out.sql),
 * jadi foto QR yang dikirim ke orang yang sudah pulang cepat basi.
 */
export function LayarCheckOut() {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const { profile } = useAuth();
  usePageTitle('Layar Check-out');
  const [event, setEvent] = useState<Event | null>(null);
  const [token, setToken] = useState<{ token: string; berlakuSampai: string } | null>(null);
  const [hitungan, setHitungan] = useState({ keluar: 0, masuk: 0 });
  const [galat, setGalat] = useState('');
  const [sekarang, setSekarang] = useState(() => Date.now());
  const [ulang, setUlang] = useState(0);

  useEffect(() => {
    if (!id || !profile) return;
    (async () => {
      const e = await eventService.getEventById(id);
      if (!e) return navigate('/dashboard');
      const tugas = profile.role === 'admin' || profile.uid === e.organizerId
        ? []
        : await petugasService.tugasSaya().catch(() => []);
      if (!aksesEvent(profile, e, tugas).checkIn || !e.wajibCheckOut) return navigate(`/event/${e.id}`);
      setEvent(e);
    })();
  }, [id, profile, navigate]);

  // Jam berdetik tiap detik untuk hitung mundur, sekaligus memicu ambil token baru.
  useEffect(() => {
    const t = setInterval(() => setSekarang(Date.now()), 1000);
    return () => clearInterval(t);
  }, []);

  const status = event ? statusJendelaCheckOut(event, sekarang) : 'belum-buka';
  const kedaluwarsa = !token || new Date(token.berlakuSampai).getTime() <= sekarang;

  useEffect(() => {
    if (!event || status !== 'buka' || !kedaluwarsa) return;
    let batal = false;
    rsvpService.layarCheckOut(event.id)
      .then(t => { if (!batal) { setToken(t); setGalat(''); } })
      .catch(err => {
        if (batal) return;
        setGalat(err instanceof Error ? err.message : 'Gagal memuat QR.');
        // Layar dibiarkan tanpa diawasi, jadi coba lagi sendiri.
        setTimeout(() => setUlang(n => n + 1), 5000);
      });
    // Penghitung ikut diperbarui setiap QR berganti.
    rsvpService.getRSVPsForEvent(event.id).then(daftar => {
      if (batal) return;
      setHitungan({
        keluar: daftar.filter(r => r.checkedOutAt).length,
        masuk: daftar.filter(r => r.status === 'checked-in').length,
      });
    }).catch(() => {});
    return () => { batal = true; };
    // sekarang tidak ikut: kedaluwarsa sudah mewakilinya.
  }, [event, status, kedaluwarsa, ulang]);

  if (!event) {
    return (
      <div className="flex min-h-dvh items-center justify-center">
        <div className="h-8 w-8 animate-spin rounded-full border-4 border-ink border-t-transparent" />
      </div>
    );
  }

  const { buka, tutup } = jendelaCheckOut(event);
  const jam = (d: Date) => d.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Jakarta' });
  const sisaDetik = token ? Math.max(0, Math.ceil((new Date(token.berlakuSampai).getTime() - sekarang) / 1000)) : 0;
  const tautan = token ? `${window.location.origin}/checkout/${event.id}?t=${token.token}` : '';

  return (
    <div className="flex min-h-dvh flex-col items-center justify-center gap-6 bg-paper p-6 text-center text-ink">
      <div className="space-y-2">
        <p className="eyebrow">{event.title}</p>
        <h1 className="editorial-title text-4xl sm:text-6xl">Check-out</h1>
        <p className="text-lg font-semibold sm:text-xl">Pindai QR ini dengan kamera ponsel sebelum pulang.</p>
      </div>

      {status === 'belum-buka' && (
        <p className="mading-note text-lg">Check-out dibuka pukul {jam(buka)} WIB, 30 menit sebelum acara selesai.</p>
      )}
      {status === 'pindai-ditutup' && (
        <p className="mading-note text-lg">Check-out sudah ditutup pukul {jam(tutup)} WIB.</p>
      )}
      {status === 'buka' && galat && <p className="mading-alert text-lg" role="alert">{galat}</p>}
      {status === 'buka' && token && (
        <>
          <div className="rounded-2xl border-4 border-ink bg-white p-5 shadow-sticker-lg">
            <QRCodeSVG
              value={tautan}
              size={420}
              bgColor="#ffffff"
              fgColor="#121212"
              level="M"
              className="h-auto w-[min(70vw,60vh)] max-w-full"
            />
          </div>
          <p className="stamp text-ink/70 tabular-nums" aria-live="off">QR berganti dalam {sisaDetik} detik</p>
          <p className="text-2xl font-extrabold tabular-nums">
            {hitungan.keluar}/{hitungan.masuk} peserta sudah check-out
          </p>
        </>
      )}

      <Button variant="ghost" onClick={() => navigate(`/event/${event.id}/scanner`)}>Kembali ke Scanner Tiket</Button>
    </div>
  );
}
