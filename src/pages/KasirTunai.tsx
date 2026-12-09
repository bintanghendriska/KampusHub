/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { FormEvent, ReactNode, useCallback, useEffect, useRef, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { Html5QrcodeScanner } from 'html5-qrcode';
import { AlertCircle, AlertTriangle, Banknote, Camera, CameraOff, CheckCircle, Mail, ScanLine } from 'lucide-react';
import { useAuth } from '../contexts/AuthContext';
import { eventService } from '../services/eventService';
import { bayarTunaiService } from '../services/bayarTunaiService';
import { petugasService } from '../services/petugasService';
import { aksesEvent } from '../lib/petugas';
import { AkunPesertaTunai, BarisRekapTunai, Event, HasilBayarTunai, PratinjauKodeBayar } from '../types';
import { Button } from '../components/ui/Button';
import { BackButton } from '../components/ui/BackButton';
import { pasangTerjemahanScanner } from '../lib/scanner-i18n';
import { eventBerbayar, formatRupiah } from '../lib/pembayaran';
import {
  formatKodeBayar,
  galatEmailPeserta,
  labelBatasTunai,
  normalisasiKodeBayar,
  setoranPerPenerima,
} from '../lib/bayar-tunai';
import { formatKodeTiket } from '../lib/ticket-code';
import { keteranganPeserta } from '../lib/peserta';
import { jamWib } from '../lib/check-in';
import { usePageTitle } from '../lib/usePageTitle';
import { useKembali } from '../lib/useKembali';
import { cn } from '../lib/utils';

const kelasIsian =
  'min-h-11 min-w-0 flex-1 rounded-lg border-2 border-ink bg-white px-3 py-2 text-base text-ink outline-none focus:shadow-sticker';

/**
 * Halaman kasir untuk menjual tiket event berbayar secara tunai. Dua jalur:
 *
 *  A. Peserta membawa kode bayar (TN-XXXX-XXXX) dari halaman event. Panitia
 *     memindai atau mengetiknya, mencocokkan nama, lalu menerima uangnya.
 *  B. Peserta datang tanpa kode. Panitia mencari akunnya lewat email,
 *     mencocokkan nama, menerima uang, dan peserta langsung terdaftar.
 *
 * Nominal selalu harga event dan tidak bisa diketik panitia. Setiap uang yang
 * diterima tercatat atas nama panitia penerimanya, dan rekapnya ada di bawah
 * untuk dicocokkan dengan setoran ke bendahara.
 */
export function KasirTunai() {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const kembali = useKembali(id ? `/event/${id}` : '/dashboard');
  const { profile } = useAuth();
  usePageTitle('Kasir Tunai');

  const [event, setEvent] = useState<Event | null>(null);
  const [loading, setLoading] = useState(true);
  const [rekap, setRekap] = useState<BarisRekapTunai[]>([]);
  const [hasil, setHasil] = useState<HasilBayarTunai | null>(null);
  const [sebagaiPetugas, setSebagaiPetugas] = useState(false);

  // Jalur A
  const [kodeKetik, setKodeKetik] = useState('');
  const [kamera, setKamera] = useState(false);
  const [pratinjau, setPratinjau] = useState<PratinjauKodeBayar | null>(null);
  const [galatKode, setGalatKode] = useState('');
  const [memprosesKode, setMemprosesKode] = useState(false);
  const scannerRef = useRef<Html5QrcodeScanner | null>(null);
  const periksaRef = useRef<(kode: string) => Promise<void>>(async () => {});

  // Jalur B
  const [email, setEmail] = useState('');
  const [akun, setAkun] = useState<AkunPesertaTunai | null>(null);
  const [galatEmail, setGalatEmail] = useState('');
  const [memprosesEmail, setMemprosesEmail] = useState(false);

  const muatRekap = useCallback(async (eventId: string) => {
    try {
      setRekap(await bayarTunaiService.rekap(eventId));
    } catch {
      // Rekap hanya pelengkap; galatnya tidak perlu menghalangi kasir.
      setRekap([]);
    }
  }, []);

  useEffect(() => {
    if (!id || !profile) return;
    const muat = async () => {
      const e = await eventService.getEventById(id);
      setEvent(e);
      if (e) {
        // Tampilan saja: yang benar-benar menolak adalah fungsi database.
        const tugas = profile.role === 'admin' || profile.uid === e.organizerId
          ? []
          : await petugasService.tugasSaya().catch(() => []);
        const akses = aksesEvent(profile, e, tugas);
        if (!akses.kasir) {
          navigate(`/event/${e.id}`);
          return;
        }
        setSebagaiPetugas(akses.sebagaiPetugas);
        await muatRekap(e.id);
      }
      setLoading(false);
    };
    void muat();
  }, [id, profile, navigate, muatRekap]);

  /* ---------- Jalur A ---------- */

  const periksaKode = async (masukan: string) => {
    if (!event) return;
    setHasil(null);
    setPratinjau(null);
    const kode = normalisasiKodeBayar(masukan);
    if (!kode) {
      setGalatKode('Kode bayar tidak dikenali. Contohnya TN-7F3K-9Q2M. Kode tiket (KH-...) dipindai di halaman Scanner Tiket.');
      return;
    }
    setGalatKode('');
    setMemprosesKode(true);
    try {
      setPratinjau(await bayarTunaiService.cekKode(event.id, kode));
      setKodeKetik(formatKodeBayar(kode));
    } catch (err) {
      setGalatKode(err instanceof Error ? err.message : 'Gagal memeriksa kode bayar.');
    } finally {
      setMemprosesKode(false);
    }
  };

  // Pemindai memanggil versi terbaru fungsi ini lewat ref.
  useEffect(() => {
    periksaRef.current = async (kode: string) => {
      setKamera(false);
      await periksaKode(kode);
    };
  });

  useEffect(() => {
    if (!kamera) return;
    scannerRef.current = new Html5QrcodeScanner(
      'reader-tunai',
      {
        fps: 10,
        qrbox: (lebar, tinggi) => {
          const sisi = Math.max(160, Math.floor(Math.min(lebar, tinggi) * 0.7));
          return { width: sisi, height: sisi };
        },
        showTorchButtonIfSupported: true,
        rememberLastUsedCamera: true,
      },
      /* verbose= */ false,
    );
    scannerRef.current.render(kode => { void periksaRef.current(kode); }, () => {});
    const wadah = document.getElementById('reader-tunai');
    const lepasTerjemahan = wadah ? pasangTerjemahanScanner(wadah) : undefined;
    return () => {
      lepasTerjemahan?.();
      scannerRef.current?.clear().catch(console.error);
      scannerRef.current = null;
    };
  }, [kamera]);

  const kirimKode = (e: FormEvent) => {
    e.preventDefault();
    void periksaKode(kodeKetik);
  };

  const terimaKode = async () => {
    if (!event || !pratinjau) return;
    setMemprosesKode(true);
    setGalatKode('');
    try {
      setHasil(await bayarTunaiService.terimaKode(event.id, pratinjau.kodeBayar));
      setPratinjau(null);
      setKodeKetik('');
      await muatRekap(event.id);
    } catch (err) {
      setGalatKode(err instanceof Error ? err.message : 'Gagal menerima pembayaran.');
    } finally {
      setMemprosesKode(false);
    }
  };

  /* ---------- Jalur B ---------- */

  const cariAkun = async (e: FormEvent) => {
    e.preventDefault();
    if (!event) return;
    setHasil(null);
    setAkun(null);
    const salah = galatEmailPeserta(email);
    if (salah) {
      setGalatEmail(salah);
      return;
    }
    setGalatEmail('');
    setMemprosesEmail(true);
    try {
      setAkun(await bayarTunaiService.cariAkun(event.id, email.trim()));
    } catch (err) {
      setGalatEmail(err instanceof Error ? err.message : 'Gagal mencari akun peserta.');
    } finally {
      setMemprosesEmail(false);
    }
  };

  const daftarkan = async () => {
    if (!event || !akun) return;
    setMemprosesEmail(true);
    setGalatEmail('');
    try {
      setHasil(await bayarTunaiService.daftarkan(event.id, akun.userId));
      setAkun(null);
      setEmail('');
      await muatRekap(event.id);
    } catch (err) {
      setGalatEmail(err instanceof Error ? err.message : 'Gagal mendaftarkan peserta.');
    } finally {
      setMemprosesEmail(false);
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

  const harga = formatRupiah(event.harga ?? 0);
  const setoran = setoranPerPenerima(rekap);
  const totalTunai = rekap.reduce((jumlah, b) => jumlah + b.jumlah, 0);

  return (
    <div className="max-w-5xl mx-auto space-y-6 sm:space-y-8">
      <div className="flex items-center gap-3 border-b-2 border-ink pb-5 sm:gap-4 sm:pb-6">
        <BackButton onClick={kembali} />
        <div className="min-w-0">
          <p className="eyebrow mb-1 truncate">{event.title}</p>
          <h2 className="editorial-title text-3xl text-ink sm:text-4xl">Kasir Tunai</h2>
        </div>
      </div>

      {!eventBerbayar(event) ? (
        <div className="mading-note">Event ini gratis, jadi tidak ada pembayaran tunai yang perlu diterima.</div>
      ) : (
        <>
          <div className="mading-note text-sm">
            Harga tiket <strong>{harga}</strong>. Terima uang hanya setelah nama di layar cocok dengan orang di depan
            Anda. Setiap pembayaran tercatat atas nama Anda dan masuk ke rekap setoran di bawah.
          </div>

          {hasil && (
            <div role="status" aria-live="polite" className="flex items-start gap-3 rounded-lg border-2 border-ink bg-daun p-4 text-ink">
              <CheckCircle size={24} className="shrink-0" />
              <div className="space-y-0.5">
                <p className="font-bold">
                  Uang {formatRupiah(hasil.jumlah)} diterima dari {hasil.nama}.
                </p>
                <p className="text-sm">{keteranganPeserta(hasil)}</p>
                {hasil.kodeTiket && (
                  <p className="text-sm font-semibold">
                    E-tiket {formatKodeTiket(hasil.kodeTiket)} sudah terbit di akun peserta.
                  </p>
                )}
              </div>
            </div>
          )}

          <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
            {/* Jalur A */}
            <section className="mading-card space-y-4 p-4 sm:p-6" aria-labelledby="judul-kode-bayar">
              <div>
                <h3 id="judul-kode-bayar" className="flex items-center gap-2 font-bold text-ink">
                  <ScanLine size={20} /> Peserta membawa kode bayar
                </h3>
                <p className="text-sm text-ink/70">
                  Kode TN-XXXX-XXXX dibuat peserta lewat tombol Bayar Tunai di halaman event.
                </p>
              </div>

              <Button variant="outline" className="w-full" onClick={() => setKamera(k => !k)}>
                {kamera ? <CameraOff size={16} className="mr-2" /> : <Camera size={16} className="mr-2" />}
                {kamera ? 'Matikan Kamera' : 'Pindai QR Kode Bayar'}
              </Button>
              {kamera && <div id="reader-tunai" className="w-full overflow-hidden rounded-lg border-2 border-ink" />}

              <form onSubmit={kirimKode} className="flex gap-2">
                <label htmlFor="kode-bayar" className="sr-only">Kode bayar</label>
                <input
                  id="kode-bayar"
                  value={kodeKetik}
                  onChange={e => setKodeKetik(e.target.value.toUpperCase())}
                  placeholder="TN-7F3K-9Q2M"
                  autoComplete="off"
                  autoCorrect="off"
                  autoCapitalize="characters"
                  enterKeyHint="go"
                  spellCheck={false}
                  className={cn(kelasIsian, 'font-mono tracking-widest')}
                />
                <Button type="submit" loading={memprosesKode && !pratinjau} disabled={!kodeKetik.trim()}>
                  Periksa
                </Button>
              </form>

              {galatKode && (
                <p className="mading-alert flex items-start gap-2 text-sm" role="alert">
                  <AlertCircle size={16} className="mt-0.5 shrink-0" /> {galatKode}
                </p>
              )}

              {pratinjau && (
                <KartuPratinjau nama={pratinjau.nama} keterangan={keteranganPeserta(pratinjau)}>
                  <p className="text-sm text-ink/70">
                    Kode {formatKodeBayar(pratinjau.kodeBayar)} · {formatRupiah(pratinjau.jumlah)}
                  </p>
                  {pratinjau.status === 'menunggu' ? (
                    <>
                      <p className="text-xs text-ink/60">Berlaku sampai {labelBatasTunai(pratinjau.batasBayar)} WIB.</p>
                      <div className="flex gap-2">
                        <Button variant="ghost" className="flex-1" onClick={() => setPratinjau(null)} disabled={memprosesKode}>
                          Batal
                        </Button>
                        <Button variant="success" className="flex-[2]" onClick={terimaKode} loading={memprosesKode}>
                          <Banknote size={16} className="mr-2" />
                          Terima {formatRupiah(pratinjau.jumlah)}
                        </Button>
                      </div>
                    </>
                  ) : pratinjau.status === 'lunas' ? (
                    <Peringatan>
                      Kode ini sudah dibayar
                      {pratinjau.dibayarPada ? ` pukul ${jamWib(pratinjau.dibayarPada)} WIB` : ''}. Jangan terima
                      uangnya lagi.
                    </Peringatan>
                  ) : (
                    <Peringatan>
                      Kode ini sudah dibatalkan atau kedaluwarsa. Minta peserta membuat kode baru, atau daftarkan
                      langsung lewat email di kolom sebelah.
                    </Peringatan>
                  )}
                </KartuPratinjau>
              )}
            </section>

            {/* Jalur B */}
            <section className="mading-card space-y-4 p-4 sm:p-6" aria-labelledby="judul-daftar-langsung">
              <div>
                <h3 id="judul-daftar-langsung" className="flex items-center gap-2 font-bold text-ink">
                  <Mail size={20} /> Daftarkan peserta langsung
                </h3>
                <p className="text-sm text-ink/70">
                  Untuk peserta tanpa kode bayar. Peserta harus sudah punya akun KampusHub; cari dengan email akunnya.
                </p>
              </div>

              <form onSubmit={cariAkun} className="flex gap-2">
                <label htmlFor="email-peserta" className="sr-only">Email akun peserta</label>
                <input
                  id="email-peserta"
                  type="email"
                  inputMode="email"
                  value={email}
                  onChange={e => setEmail(e.target.value)}
                  placeholder="email@contoh.com"
                  autoComplete="off"
                  autoCapitalize="none"
                  spellCheck={false}
                  enterKeyHint="search"
                  className={kelasIsian}
                />
                <Button type="submit" loading={memprosesEmail && !akun} disabled={!email.trim()}>
                  Cari
                </Button>
              </form>

              {galatEmail && (
                <p className="mading-alert flex items-start gap-2 text-sm" role="alert">
                  <AlertCircle size={16} className="mt-0.5 shrink-0" /> {galatEmail}
                </p>
              )}

              {akun && (
                <KartuPratinjau nama={akun.nama} keterangan={keteranganPeserta(akun)}>
                  {akun.sudahTerdaftar ? (
                    <Peringatan>Peserta ini sudah terdaftar di event ini. Jangan terima uangnya.</Peringatan>
                  ) : (
                    <div className="flex gap-2">
                      <Button variant="ghost" className="flex-1" onClick={() => setAkun(null)} disabled={memprosesEmail}>
                        Batal
                      </Button>
                      <Button variant="success" className="flex-[2]" onClick={daftarkan} loading={memprosesEmail}>
                        <Banknote size={16} className="mr-2" />
                        Terima {harga} & Daftarkan
                      </Button>
                    </div>
                  )}
                </KartuPratinjau>
              )}
            </section>
          </div>

          {/* Rekap setoran */}
          <section className="mading-card space-y-4 p-4 sm:p-6" aria-labelledby="judul-rekap-tunai">
            <div className="flex flex-wrap items-baseline justify-between gap-2">
              <h3 id="judul-rekap-tunai" className="font-editorial text-xl font-extrabold text-ink">
                {sebagaiPetugas ? 'Uang yang Anda Terima' : 'Rekap Setoran Tunai'}
              </h3>
              <span className="stamp tabular-nums text-ink">
                {rekap.length} transaksi · {formatRupiah(totalTunai)}
              </span>
            </div>

            {rekap.length === 0 ? (
              <p className="text-sm text-ink/60">Belum ada pembayaran tunai yang diterima.</p>
            ) : (
              <>
                <ul className="grid grid-cols-1 gap-2 sm:grid-cols-2">
                  {setoran.map((s, i) => (
                    <li key={`${s.penerima}-${i}`} className="flex items-center justify-between gap-3 rounded-lg border-2 border-ink bg-paper p-3">
                      <span className="min-w-0">
                        <span className="block truncate font-bold text-ink">{s.penerima}</span>
                        <span className="block text-xs text-ink/60">{s.jumlahTransaksi} transaksi</span>
                      </span>
                      <span className="font-semibold tabular-nums text-ink">{formatRupiah(s.total)}</span>
                    </li>
                  ))}
                </ul>
                <p className="text-xs text-ink/60">
                  {sebagaiPetugas
                    ? 'Sebagai petugas, Anda hanya melihat uang yang Anda terima sendiri. Setorkan jumlah ini ke penyelenggara.'
                    : 'Total per penerima di atas harus sama dengan uang yang disetor tiap panitia dan petugas ke bendahara.'}
                </p>

                <ul className="divide-y-2 divide-ink/10">
                  {rekap.map(b => (
                    <BarisRekap
                      key={b.orderId}
                      baris={b}
                      bolehBatalkan={profile?.role === 'admin'}
                      onBatalkan={async alasan => {
                        await bayarTunaiService.batalkanTerima(b.orderId, alasan);
                        setHasil(null);
                        await muatRekap(event.id);
                      }}
                    />
                  ))}
                </ul>
              </>
            )}
          </section>
        </>
      )}
    </div>
  );
}

/**
 * Satu pembayaran di rekap setoran. Admin bisa membatalkan penerimaan yang
 * keliru, misalnya Terima tertekan padahal uangnya belum diserahkan. Panitia
 * tidak diberi tombol ini, dan database juga menolaknya.
 */
function BarisRekap({
  baris,
  bolehBatalkan,
  onBatalkan,
}: {
  baris: BarisRekapTunai;
  bolehBatalkan: boolean;
  onBatalkan: (alasan: string) => Promise<void>;
}) {
  const [membuka, setMembuka] = useState(false);
  const [alasan, setAlasan] = useState('');
  const [memproses, setMemproses] = useState(false);
  const [galat, setGalat] = useState('');

  const kirim = async (e: FormEvent) => {
    e.preventDefault();
    if (alasan.trim().length < 10) {
      setGalat('Tuliskan alasan pembatalan, minimal 10 karakter.');
      return;
    }
    setMemproses(true);
    setGalat('');
    try {
      await onBatalkan(alasan.trim());
    } catch (err) {
      setGalat(err instanceof Error ? err.message : 'Gagal membatalkan pembayaran.');
      setMemproses(false);
    }
  };

  return (
    <li className="space-y-2 py-2.5 text-sm">
      <div className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
        <span className="min-w-0 flex-1 basis-40">
          <span className="block truncate font-bold text-ink">{baris.nama}</span>
          <span className="block text-xs text-ink/60">
            {jamWib(baris.dibayarPada)} WIB · diterima {baris.penerima} ·{' '}
            {baris.jalur === 'kode' ? 'lewat kode bayar' : 'didaftarkan langsung'}
          </span>
        </span>
        <span className="ml-auto flex items-center gap-2">
          <span className="font-semibold tabular-nums text-ink">{formatRupiah(baris.jumlah)}</span>
          {bolehBatalkan && !membuka && (
            <Button size="sm" variant="ghost" onClick={() => setMembuka(true)}>
              Batalkan
            </Button>
          )}
        </span>
      </div>

      {membuka && (
        <form onSubmit={kirim} className="space-y-2 rounded-lg border-2 border-ink bg-paper p-3">
          <label htmlFor={`alasan-${baris.orderId}`} className="block text-xs font-bold text-ink">
            Alasan pembatalan. Tiket {baris.nama} dicabut, dan alasannya dikirim ke peserta serta penerima uang.
          </label>
          <input
            id={`alasan-${baris.orderId}`}
            value={alasan}
            onChange={e => setAlasan(e.target.value)}
            placeholder="Contoh: uang belum diserahkan peserta"
            className={cn(kelasIsian, 'w-full')}
          />
          {galat && <p className="mading-alert text-xs" role="alert">{galat}</p>}
          <div className="flex gap-2">
            <Button type="button" size="sm" variant="ghost" className="flex-1" onClick={() => setMembuka(false)} disabled={memproses}>
              Tidak jadi
            </Button>
            <Button type="submit" size="sm" variant="danger" className="flex-1" loading={memproses}>
              Batalkan Pembayaran
            </Button>
          </div>
        </form>
      )}
    </li>
  );
}

function KartuPratinjau({ nama, keterangan, children }: { nama: string; keterangan: string; children: ReactNode }) {
  return (
    <div className="space-y-3 rounded-lg border-2 border-ink bg-paper p-4">
      <div>
        <p className="eyebrow">Cocokkan dengan orang di depan Anda</p>
        <p className="font-editorial text-xl font-extrabold text-ink">{nama || 'Tanpa nama'}</p>
        <p className="text-sm text-ink/70">{keterangan}</p>
      </div>
      {children}
    </div>
  );
}

function Peringatan({ children }: { children: ReactNode }) {
  return (
    <p className="flex items-start gap-2 rounded-lg border-2 border-ink bg-stabilo p-3 text-sm font-semibold text-ink" role="alert">
      <AlertTriangle size={16} className="mt-0.5 shrink-0" /> <span>{children}</span>
    </p>
  );
}
