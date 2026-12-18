/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { FormEvent, useEffect, useRef, useState } from 'react';
import { useParams, useNavigate } from 'react-router-dom';
import { Html5QrcodeScanner } from 'html5-qrcode';
import { pasangTerjemahanScanner } from '../lib/scanner-i18n';
import { useAuth } from '../contexts/AuthContext';
import { eventService } from '../services/eventService';
import { rsvpService } from '../services/rsvpService';
import { petugasService } from '../services/petugasService';
import { aksesEvent } from '../lib/petugas';
import { Event, RSVP } from '../types';
import { CheckCircle, AlertCircle, AlertTriangle, LogOut, ScanLine, Search, Keyboard, MonitorUp } from 'lucide-react';
import { Button } from '../components/ui/Button';
import { BackButton } from '../components/ui/BackButton';
import { StatusPill } from '../components/ui/StatusPill';
import { PhaseTag } from '../components/ui/PhaseTag';
import { getEventPhase } from '../lib/event-phase';
import { abaikanPindaiBeruntun, jamWib, jendelaCheckIn, jendelaCheckOut, labelMetodeCheckIn, statusJendelaCheckIn, statusJendelaCheckOut } from '../lib/check-in';
import { formatKodeTiket, normalisasiKodeTiket } from '../lib/ticket-code';
import { keteranganPeserta } from '../lib/peserta';
import { usePageTitle } from '../lib/usePageTitle';
import { useKembali } from '../lib/useKembali';
import { cn } from '../lib/utils';

/** Kamera berhenti sebentar setelah satu tiket supaya petugas sempat membaca hasilnya. */
const JEDA_LANJUT_PINDAI_MS = 1_500;
/** Lama hasil pindai tampil sebelum hilang sendiri. */
const TAMPIL_HASIL_MS = 6_000;

type HasilTampil =
  | { jenis: 'baru' | 'ulang'; peserta: RSVP }
  | { jenis: 'galat'; pesan: string };

function waktuPanjang(waktu: Date): string {
  return waktu.toLocaleString('id-ID', {
    weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Jakarta',
  });
}

export function TicketScanner() {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  // Kembali ke halaman sebelumnya; kalau dibuka langsung dari tautan, ke detail event.
  const kembali = useKembali(id ? `/event/${id}` : '/dashboard');
  const { profile } = useAuth();
  const [event, setEvent] = useState<Event | null>(null);
  const [rsvps, setRsvps] = useState<RSVP[]>([]);
  const [loading, setLoading] = useState(true);
  const [sekarang, setSekarang] = useState(() => Date.now());
  const [hasil, setHasil] = useState<HasilTampil | null>(null);
  const [kodeKetik, setKodeKetik] = useState('');
  const [memprosesKode, setMemprosesKode] = useState(false);
  const [cari, setCari] = useState('');
  const [konfirmasiId, setKonfirmasiId] = useState<string | null>(null);
  const [memprosesId, setMemprosesId] = useState<string | null>(null);
  const [sebagaiPetugas, setSebagaiPetugas] = useState(false);
  // Hanya bisa 'keluar' di event yang mewajibkan check-out.
  const [mode, setMode] = useState<'masuk' | 'keluar'>('masuk');
  const scannerRef = useRef<Html5QrcodeScanner | null>(null);
  const prosesPindaiRef = useRef<(kode: string) => Promise<void>>(async () => {});
  // Kamera membaca QR berkali-kali per detik. Tanpa kunci ini, satu tiket
  // yang masih diarahkan ke kamera dikirim ulang dan tampil "sudah check-in".
  const sedangPindaiRef = useRef(false);
  const pindaiTerakhirRef = useRef<{ kunci: string; waktu: number } | null>(null);
  const timerHasilRef = useRef<number | undefined>(undefined);
  const timerLanjutRef = useRef<number | undefined>(undefined);
  usePageTitle('Scanner Tiket');

  useEffect(() => {
    if (!id || !profile) return;

    const fetchEvent = async () => {
      const e = await eventService.getEventById(id);
      setEvent(e);
      if (e) {
        // Tampilan saja: yang benar-benar menolak adalah fungsi database.
        // Daftar tugas hanya diambil untuk akun yang bukan penyelenggara atau admin.
        const tugas = profile.role === 'admin' || profile.uid === e.organizerId
          ? []
          : await petugasService.tugasSaya().catch(() => []);
        const akses = aksesEvent(profile, e, tugas);
        if (!akses.checkIn) {
          navigate(`/event/${e.id}`);
          return;
        }
        setSebagaiPetugas(akses.sebagaiPetugas);
        setRsvps(await rsvpService.getRSVPsForEvent(id));
      }
      setLoading(false);
    };

    fetchEvent();
  }, [id, profile, navigate]);

  // Jendela check-in dihitung ulang tiap menit, supaya kamera menyala sendiri
  // saat check-in dibuka dan mati saat pindai ditutup.
  useEffect(() => {
    const timer = setInterval(() => setSekarang(Date.now()), 60_000);
    return () => clearInterval(timer);
  }, []);

  const keluar = mode === 'keluar';
  const aksi = keluar ? 'check-out' : 'check-in';
  const statusJendela = !event
    ? 'belum-buka'
    : keluar ? statusJendelaCheckOut(event, sekarang) : statusJendelaCheckIn(event, sekarang);
  const bolehPindai = statusJendela === 'buka';

  const muatUlangDaftar = async () => {
    if (!event) return;
    setRsvps(await rsvpService.getRSVPsForEvent(event.id));
  };

  /** Mengembalikan true kalau check-in tercatat, baik baru maupun ulang. */
  const prosesKode = async (kode: string, cara: 'qr' | 'kode'): Promise<boolean> => {
    if (!event) return false;
    // Hasil baru jangan sampai ikut terhapus oleh pengatur waktu hasil sebelumnya.
    window.clearTimeout(timerHasilRef.current);
    try {
      const h = keluar
        ? await rsvpService.checkOutRSVP(event.id, kode, cara)
        : await rsvpService.checkInRSVP(event.id, kode, cara);
      setHasil({ jenis: h.ulang ? 'ulang' : 'baru', peserta: h.peserta });
      await muatUlangDaftar();
      return true;
    } catch (err) {
      // Pesan dari database sudah menjelaskan sebabnya: tiket event lain,
      // di luar jendela check-in, daftar tunggu, atau kode tidak dikenal.
      setHasil({ jenis: 'galat', pesan: err instanceof Error ? err.message : 'Tiket tidak valid.' });
      return false;
    }
  };

  // Pemindai memanggil versi terbaru fungsi ini lewat ref, tanpa perlu
  // dipasang ulang setiap kali daftar peserta berubah.
  useEffect(() => {
    prosesPindaiRef.current = async (teks: string) => {
      // Satu tiket diproses sampai selesai sebelum tiket berikutnya diterima.
      if (sedangPindaiRef.current) return;
      const kunci = `${mode}:${normalisasiKodeTiket(teks) ?? teks.trim()}`;
      // Tiket yang baru saja dicatat dan masih ada di depan kamera diabaikan.
      // Hasilnya tetap tampil, jadi petugas tidak melihat "sudah check-in"
      // palsu untuk orang yang barusan berhasil.
      if (abaikanPindaiBeruntun(pindaiTerakhirRef.current, kunci)) return;

      sedangPindaiRef.current = true;
      // pause() melempar galat jika pemindai tidak sedang memakai kamera,
      // misalnya saat memindai dari berkas gambar. Tiketnya tetap diproses.
      try { scannerRef.current?.pause(); } catch { /* tidak sedang memindai */ }
      try {
        await prosesKode(teks, 'qr');
      } finally {
        pindaiTerakhirRef.current = { kunci, waktu: Date.now() };
        timerHasilRef.current = window.setTimeout(() => setHasil(null), TAMPIL_HASIL_MS);
        timerLanjutRef.current = window.setTimeout(() => {
          try { scannerRef.current?.resume(); } catch { /* sudah berjalan atau sudah ditutup */ }
          sedangPindaiRef.current = false;
        }, JEDA_LANJUT_PINDAI_MS);
      }
    };
  });

  // Pengatur waktu tidak boleh berjalan setelah halaman ditinggalkan.
  useEffect(() => () => {
    window.clearTimeout(timerHasilRef.current);
    window.clearTimeout(timerLanjutRef.current);
  }, []);

  useEffect(() => {
    if (loading || !event || !bolehPindai) return;

    scannerRef.current = new Html5QrcodeScanner(
      'reader',
      {
        fps: 10,
        // Kotak bidik 70% dari sisi terpendek kamera, supaya pas di layar
        // ponsel sempit maupun lebar.
        qrbox: (lebar, tinggi) => {
          const sisi = Math.max(160, Math.floor(Math.min(lebar, tinggi) * 0.7));
          return { width: sisi, height: sisi };
        },
        // Tombol senter untuk lokasi acara yang gelap, kalau kamera ponsel mendukung.
        showTorchButtonIfSupported: true,
        rememberLastUsedCamera: true,
      },
      /* verbose= */ false,
    );
    scannerRef.current.render(kode => { void prosesPindaiRef.current(kode); }, () => {});

    // Pustaka merender antarmukanya sendiri dalam bahasa Inggris dan menyisipkan
    // tautan ke situs pembuatnya. Keduanya dirapikan setelah render.
    const wadah = document.getElementById('reader');
    const lepasTerjemahan = wadah ? pasangTerjemahanScanner(wadah) : undefined;

    return () => {
      lepasTerjemahan?.();
      scannerRef.current?.clear().catch(console.error);
      scannerRef.current = null;
    };
  }, [loading, event, bolehPindai]);

  const kirimKodeKetik = async (e: FormEvent) => {
    e.preventDefault();
    const kode = normalisasiKodeTiket(kodeKetik);
    if (!kode) {
      setHasil({ jenis: 'galat', pesan: 'Format kode tidak dikenali. Contohnya KH-7F3K-9Q2M.' });
      return;
    }
    setMemprosesKode(true);
    if (await prosesKode(kode, 'kode')) setKodeKetik('');
    setMemprosesKode(false);
  };

  const checkInManual = async (peserta: RSVP) => {
    if (!event) return;
    window.clearTimeout(timerHasilRef.current);
    setMemprosesId(peserta.userId);
    try {
      const h = keluar
        ? await rsvpService.checkOutManual(event.id, peserta.userId)
        : await rsvpService.checkInManual(event.id, peserta.userId);
      setHasil({ jenis: h.ulang ? 'ulang' : 'baru', peserta: h.peserta });
      await muatUlangDaftar();
    } catch (err) {
      setHasil({ jenis: 'galat', pesan: err instanceof Error ? err.message : 'Silakan coba lagi.' });
    } finally {
      setMemprosesId(null);
      setKonfirmasiId(null);
    }
  };

  if (loading) {
    return (
      <div className="flex items-center justify-center p-20">
        <div className="h-8 w-8 animate-spin rounded-full border-4 border-ink border-t-transparent" />
      </div>
    );
  }

  if (!event) return null;

  const phase = getEventPhase(event, sekarang);
  const { buka, tutupPindai } = jendelaCheckIn(event);
  const jendelaKeluar = jendelaCheckOut(event);
  const attendees = rsvps.filter(r => r.status !== 'waitlist');
  const checkedInCount = attendees.filter(r => r.status === 'checked-in').length;
  const checkedOutCount = attendees.filter(r => r.checkedOutAt).length;
  // Mode check-out menghitung dari peserta yang sudah check-in.
  const [tercatat, dari] = keluar ? [checkedOutCount, checkedInCount] : [checkedInCount, attendees.length];
  const progress = dari ? (tercatat / dari) * 100 : 0;

  const kataCari = cari.trim().toLowerCase();
  const daftarTampil = attendees
    .filter(r => {
      if (!kataCari) return true;
      const teks = [r.userName, r.kodeTiket ? formatKodeTiket(r.kodeTiket) : '', r.kodeTiket ?? '', keteranganPeserta(r)]
        .join(' ')
        .toLowerCase();
      return teks.includes(kataCari);
    })
    .sort((a, b) => a.userName.localeCompare(b.userName, 'id'));

  return (
    <div className="max-w-5xl mx-auto space-y-6 sm:space-y-8">
      <div className="flex items-center gap-3 border-b-2 border-ink pb-5 sm:gap-4 sm:pb-6">
        <BackButton onClick={kembali} />
        <div className="min-w-0">
          <p className="eyebrow mb-1 truncate">{event.title}</p>
          <div className="flex flex-wrap items-center gap-2 sm:gap-3">
            <h2 className="editorial-title text-3xl text-ink sm:text-4xl">Scanner Tiket</h2>
            <PhaseTag phase={phase} />
          </div>
        </div>
      </div>

      {sebagaiPetugas && (
        <p className="mading-note" role="status">
          Anda bertugas sebagai petugas check-in di event ini{event.wajibCheckOut ? ', termasuk check-out' : ''}. Setiap
          catatan kehadiran tercatat atas nama Anda, dan tugas ini berakhir sendiri 1 jam setelah acara selesai.
        </p>
      )}

      {event.wajibCheckOut && (
        <div className="flex flex-wrap items-center gap-3">
          <div className="inline-flex rounded-lg border-2 border-ink bg-white p-1" role="group" aria-label="Jenis absen">
            {(['masuk', 'keluar'] as const).map(m => (
              <button
                key={m}
                type="button"
                aria-pressed={mode === m}
                onClick={() => { setMode(m); setHasil(null); setKonfirmasiId(null); }}
                className={cn(
                  'min-h-10 rounded-md px-4 text-sm font-bold text-ink',
                  mode === m && (m === 'keluar' ? 'bg-pulpen text-white' : 'bg-stabilo'),
                )}
              >
                {m === 'masuk' ? 'Check-in' : 'Check-out'}
              </button>
            ))}
          </div>
          <Button variant="outline" onClick={() => navigate(`/event/${event.id}/layar-check-out`)}>
            <MonitorUp size={16} className="mr-2" />
            Buka layar check-out
          </Button>
          <p className="basis-full text-xs text-ink/70">
            Event ini mewajibkan check-out. Cara utamanya: tampilkan layar check-out di TV atau proyektor, lalu peserta
            memindainya sendiri. Mode Check-out di sini adalah cadangan untuk peserta yang ponselnya bermasalah.
          </p>
        </div>
      )}

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <section className="mading-card p-4 space-y-5 sm:p-6">
          <div className="flex items-center gap-2 text-ink font-bold">
            <ScanLine size={20} />
            {keluar ? 'Pindai QR Tiket untuk Check-out' : 'Pindai QR Tiket'}
          </div>

          {keluar && statusJendela === 'belum-buka' && (
            <div className="mading-note" role="status">
              Check-out dibuka {waktuPanjang(jendelaKeluar.buka)} WIB, 2 jam sebelum acara selesai.
            </div>
          )}
          {keluar && statusJendela === 'pindai-ditutup' && (
            <div className="rounded-lg border-2 border-ink bg-ink p-3 text-sm font-semibold text-white" role="status">
              Pindai check-out sudah ditutup sejak {waktuPanjang(jendelaKeluar.tutup)} WIB. Peserta yang hadir sampai
              akhir tapi belum tercatat bisa dicatat lewat Check-out Manual di daftar.
            </div>
          )}

          {!keluar && statusJendela === 'belum-buka' && (
            <div className="mading-note" role="status">
              Check-in dibuka {waktuPanjang(buka)} WIB, 2 jam sebelum acara dimulai. Kamera pemindai
              menyala sendiri saat waktunya tiba.
            </div>
          )}
          {!keluar && statusJendela === 'buka' && (phase === 'upcoming' || phase === 'soon') && (
            <div className="mading-note" role="status">
              Acara belum mulai, tapi check-in sudah dibuka untuk peserta yang datang lebih awal.
            </div>
          )}
          {!keluar && statusJendela === 'pindai-ditutup' && (
            <div className="rounded-lg border-2 border-ink bg-ink p-3 text-sm font-semibold text-white" role="status">
              Pindai dan ketik kode sudah ditutup sejak {waktuPanjang(tutupPindai)} WIB. Peserta yang
              benar-benar hadir tapi belum tercatat bisa dicatat lewat Check-in Manual di daftar.
            </div>
          )}

          {hasil && (
            <div
              role="status"
              aria-live="polite"
              className={cn(
                'p-4 rounded-lg border-2 border-ink flex items-start gap-3 text-ink',
                // Check-in berhasil hijau, check-out berhasil biru, supaya petugas
                // langsung tahu mode yang sedang dipakai tanpa membaca teksnya.
                hasil.jenis === 'baru' && (keluar ? 'bg-pulpen text-white' : 'bg-daun'),
                hasil.jenis === 'ulang' && 'bg-stabilo',
                hasil.jenis === 'galat' && 'bg-spidol',
              )}
            >
              {hasil.jenis === 'baru' && (keluar
                ? <LogOut size={24} className="shrink-0" />
                : <CheckCircle size={24} className="shrink-0" />)}
              {hasil.jenis === 'ulang' && <AlertTriangle size={24} className="shrink-0" />}
              {hasil.jenis === 'galat' && <AlertCircle size={24} className="shrink-0" />}
              {hasil.jenis === 'galat' ? (
                <p className="font-bold">Gagal {aksi}. {hasil.pesan}</p>
              ) : (
                <div className="space-y-0.5">
                  <span
                    className={cn(
                      'sticker mb-1',
                      // Di kotak biru penandanya putih, di kotak kuning penandanya biru.
                      !keluar ? 'bg-white text-ink' : hasil.jenis === 'baru' ? 'bg-white text-pulpen' : 'bg-pulpen text-white',
                    )}
                  >
                    {keluar ? 'Check-out' : 'Check-in'}
                  </span>
                  <p className="font-bold">
                    {hasil.jenis === 'baru' ? `Berhasil ${aksi}: ` : `Sudah ${aksi} sebelumnya: `}
                    {hasil.peserta.userName}
                  </p>
                  <p className="text-sm">{keteranganPeserta(hasil.peserta)}</p>
                  {hasil.jenis === 'ulang' && (keluar ? hasil.peserta.checkedOutAt : hasil.peserta.checkedInAt) && (
                    <p className="text-sm font-semibold">
                      Tercatat pukul {jamWib((keluar ? hasil.peserta.checkedOutAt : hasil.peserta.checkedInAt)!)} WIB lewat{' '}
                      {labelMetodeCheckIn(keluar ? hasil.peserta.metodeCheckOut : hasil.peserta.metodeCheckIn).toLowerCase()}. Pastikan orangnya sama.
                    </p>
                  )}
                </div>
              )}
            </div>
          )}

          {bolehPindai && (
            <>
              {/* Bingkai scanner tebal dengan sudut stabilo */}
              <div className="relative rounded-lg border-2 border-ink bg-paper p-2">
                <span className="absolute -left-1.5 -top-1.5 w-6 h-6 border-l-4 border-t-4 border-stabilo rounded-tl-md" aria-hidden="true" />
                <span className="absolute -right-1.5 -top-1.5 w-6 h-6 border-r-4 border-t-4 border-stabilo rounded-tr-md" aria-hidden="true" />
                <span className="absolute -left-1.5 -bottom-1.5 w-6 h-6 border-l-4 border-b-4 border-stabilo rounded-bl-md" aria-hidden="true" />
                <span className="absolute -right-1.5 -bottom-1.5 w-6 h-6 border-r-4 border-b-4 border-stabilo rounded-br-md" aria-hidden="true" />
                <div id="reader" className="w-full rounded-md overflow-hidden"></div>
              </div>

              <form onSubmit={kirimKodeKetik} className="space-y-2">
                <label htmlFor="kode-tiket" className="flex items-center gap-2 text-sm font-bold text-ink">
                  <Keyboard size={16} />
                  QR tidak terbaca? Ketik kode tiketnya
                </label>
                <div className="flex gap-2">
                  <input
                    id="kode-tiket"
                    value={kodeKetik}
                    onChange={e => setKodeKetik(e.target.value.toUpperCase())}
                    placeholder="KH-7F3K-9Q2M"
                    autoComplete="off"
                    autoCorrect="off"
                    autoCapitalize="characters"
                    enterKeyHint="go"
                    spellCheck={false}
                    className="min-h-11 min-w-0 flex-1 rounded-lg border-2 border-ink bg-white px-3 py-2 font-mono text-base tracking-widest text-ink outline-none focus:shadow-sticker"
                  />
                  <Button type="submit" loading={memprosesKode} disabled={!kodeKetik.trim()}>
                    {keluar ? 'Check-out' : 'Check-in'}
                  </Button>
                </div>
              </form>
            </>
          )}
        </section>

        {/*
          * Di layar besar daftar punya tinggi tetap dan menggulir sendiri di
          * samping kamera. Di ponsel daftar mengikuti halaman, supaya tidak ada
          * area gulir di dalam area gulir yang menjebak jempol.
          */}
        <section className="mading-card p-4 flex flex-col sm:p-6 lg:h-[640px]">
          <div className="space-y-3 mb-4">
            <div className="flex items-baseline justify-between gap-3">
              <h3 className="font-editorial font-extrabold text-xl text-ink">Daftar Kehadiran</h3>
              <span className="stamp text-ink tabular-nums">{tercatat}/{dari} {keluar ? 'check-out' : 'hadir'}</span>
            </div>
            <div className="h-3 rounded-md border-2 border-ink bg-white overflow-hidden" aria-hidden="true">
              <div className={`h-full bg-daun ${progress > 0 ? 'border-r-2 border-ink' : ''}`} style={{ width: `${progress}%` }} />
            </div>
            <label className="relative block">
              <span className="sr-only">Cari peserta</span>
              <Search size={16} className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-ink/50" />
              <input
                type="search"
                enterKeyHint="search"
                value={cari}
                onChange={e => setCari(e.target.value)}
                placeholder="Cari nama, kode tiket, atau asal"
                className="w-full min-h-11 rounded-lg border-2 border-ink bg-white py-2 pl-9 pr-3 text-base text-ink outline-none focus:shadow-sticker sm:text-sm"
              />
            </label>
          </div>
          <div className="space-y-2.5 lg:flex-1 lg:overflow-y-auto lg:pr-1">
            {daftarTampil.map(rsvp => {
              // Di mode check-out, "sudah tercatat" berarti sudah check-out, dan
              // peserta yang belum check-in tidak bisa dicatat sama sekali.
              const hadir = keluar ? !!rsvp.checkedOutAt : rsvp.status === 'checked-in';
              const belumMasuk = keluar && rsvp.status !== 'checked-in';
              const jam = keluar ? rsvp.checkedOutAt : rsvp.checkedInAt;
              const minta = konfirmasiId === rsvp.userId;
              return (
                <div key={rsvp.id} className="flex flex-wrap items-center justify-between gap-x-3 gap-y-2 p-3 rounded-lg border-2 border-ink/15 bg-paper">
                  <div className="min-w-0 flex-1 basis-40">
                    <p className="font-bold text-sm text-ink truncate">{rsvp.userName}</p>
                    <p className="text-xs text-ink/70 truncate">{keteranganPeserta(rsvp)}</p>
                    {rsvp.kodeTiket && <p className="stamp text-ink/60">{formatKodeTiket(rsvp.kodeTiket)}</p>}
                  </div>
                  {/*
                    * ml-auto: di layar sempit bagian kanan turun ke baris kedua. Tanpa
                    * ini ia menempel di kiri, di bawah nama, dan terbaca seperti bagian
                    * dari keterangan peserta.
                    */}
                  {hadir ? (
                    <div className="ml-auto shrink-0 text-right space-y-1">
                      <StatusPill status={keluar ? 'checked-out' : 'checked-in'} label={keluar ? 'Check-out' : 'Hadir'} />
                      {jam && (
                        <p className="stamp text-ink/60">
                          {jamWib(jam)} · {labelMetodeCheckIn(keluar ? rsvp.metodeCheckOut : rsvp.metodeCheckIn)}
                        </p>
                      )}
                    </div>
                  ) : belumMasuk ? (
                    <span className="ml-auto shrink-0 text-xs font-semibold text-ink/60">Belum check-in</span>
                  ) : minta ? (
                    // Di ponsel pindah ke baris sendiri selebar kartu, supaya nama tetap terbaca.
                    <div className="flex w-full gap-2 sm:w-auto sm:shrink-0">
                      <Button size="sm" variant="ghost" className="flex-1 sm:flex-none" onClick={() => setKonfirmasiId(null)} disabled={memprosesId === rsvp.userId}>
                        Batal
                      </Button>
                      <Button size="sm" variant="success" className="flex-1 sm:flex-none" loading={memprosesId === rsvp.userId} onClick={() => checkInManual(rsvp)}>
                        {keluar ? 'Yakin check-out' : 'Yakin hadir'}
                      </Button>
                    </div>
                  ) : (
                    <Button
                      size="sm"
                      variant="outline"
                      className="ml-auto shrink-0"
                      onClick={() => setKonfirmasiId(rsvp.userId)}
                      disabled={statusJendela === 'belum-buka'}
                      title={statusJendela === 'belum-buka' ? `${keluar ? 'Check-out' : 'Check-in'} belum dibuka` : undefined}
                    >
                      {keluar ? 'Check-out Manual' : 'Check-in Manual'}
                    </Button>
                  )}
                </div>
              );
            })}
            {attendees.length === 0 && (
              <p className="text-center text-ink/60 text-sm mt-10">Belum ada peserta.</p>
            )}
            {attendees.length > 0 && daftarTampil.length === 0 && (
              <p className="text-center text-ink/60 text-sm mt-10">Tidak ada peserta yang cocok dengan "{cari}".</p>
            )}
          </div>
        </section>
      </div>
    </div>
  );
}
