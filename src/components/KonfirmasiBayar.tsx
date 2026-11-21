/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { useState } from 'react';
import { Link } from 'react-router-dom';
import { Clock, QrCode, ShieldCheck, Tag, Ticket, Wallet, X } from 'lucide-react';
import { Modal } from './ui/Modal';
import { Button } from './ui/Button';
import { Input } from './ui/Input';
import { Event, UserProfile } from '../types';
import { labelJadwal } from '../lib/jadwal';
import { keteranganPeserta } from '../lib/peserta';
import { BATAS_BAYAR_MENIT, formatRupiah } from '../lib/pembayaran';
import { galatKode, normalisasiKode } from '../lib/voucher';
import { voucherService } from '../services/voucherService';

/**
 * Langkah pertama event berbayar: ringkasan pesanan satu layar penuh sebelum
 * jendela Midtrans dibuka, seperti halaman checkout di situs tiket. Tombol
 * Bayar baru aktif setelah peserta mencentang persetujuan, jadi tagihan dan
 * tahanan kursi tidak pernah dibuat karena salah pencet.
 */
export function KonfirmasiBayar({
  event,
  profil,
  memproses,
  pesan,
  onBatal,
  onBayar,
}: {
  event: Pick<Event, 'id' | 'title' | 'date' | 'endDate' | 'location' | 'organizerName' | 'harga'>;
  profil: Pick<UserProfile, 'name' | 'email' | 'jenisPeserta' | 'asalInstansi' | 'fakultas' | 'jurusan' | 'angkatan'>;
  memproses: boolean;
  /** Galat dari langkah sebelumnya, misalnya Midtrans menolak transaksi. */
  pesan: string;
  onBatal: () => void;
  /** Kode voucher yang terpakai ikut dikirim; potongannya tetap dihitung server. */
  onBayar: (kodeVoucher?: string) => void;
}) {
  const [setuju, setSetuju] = useState(false);
  const [kode, setKode] = useState('');
  const [memeriksa, setMemeriksa] = useState(false);
  const [galatVoucher, setGalatVoucher] = useState('');
  /** Voucher yang sudah lolos pemeriksaan; potongannya tetap diperiksa ulang server. */
  const [dipakai, setDipakai] = useState<{ kode: string; potongan: number; totalBayar: number } | null>(null);

  const hargaPenuh = event.harga ?? 0;
  const harga = formatRupiah(hargaPenuh);
  const total = formatRupiah(dipakai ? dipakai.totalBayar : hargaPenuh);

  const pakaiVoucher = async () => {
    const salah = galatKode(kode);
    if (salah) {
      setGalatVoucher(salah);
      return;
    }
    setMemeriksa(true);
    setGalatVoucher('');
    try {
      const hasil = await voucherService.periksa(event.id, kode);
      if (hasil.sah && hasil.kode) {
        setDipakai({
          kode: hasil.kode,
          potongan: hasil.potongan ?? 0,
          totalBayar: hasil.totalBayar ?? hargaPenuh,
        });
      } else {
        setDipakai(null);
        setGalatVoucher(hasil.alasan ?? 'Kode voucher tidak bisa dipakai.');
      }
    } catch (err) {
      setGalatVoucher(err instanceof Error ? err.message : 'Gagal memeriksa voucher. Coba lagi.');
    } finally {
      setMemeriksa(false);
    }
  };

  const lepasVoucher = () => {
    setDipakai(null);
    setKode('');
    setGalatVoucher('');
  };

  return (
    <Modal
      // Selama tagihan sedang dibuat, dialog tidak boleh tertutup setengah jalan.
      onClose={memproses ? () => {} : onBatal}
      label="Konfirmasi pembayaran"
      // Ponsel: satu layar penuh. Layar besar: kartu di tengah.
      //
      // Kartunya sendiri tidak menggulir (overflow-hidden). Yang menggulir
      // hanya isi di dalamnya, sedangkan bar tombol duduk di luar daerah
      // gulir sebagai saudara kandungnya. Sebelumnya bar itu memakai sticky
      // di dalam daerah gulir, sehingga kotak persetujuan di atasnya selalu
      // tertutup separuh dan tidak bisa digulir melewatinya.
      className="flex h-dvh max-h-dvh max-w-lg flex-col overflow-hidden rounded-t-none sm:h-auto sm:max-h-[calc(100dvh-2rem)] sm:rounded-xl"
    >
      <div className="flex min-h-0 flex-1 flex-col gap-5 overflow-y-auto overscroll-contain pb-1">
        <div className="pr-8">
          <p className="eyebrow mb-1">Konfirmasi pendaftaran · langkah 1 dari 2</p>
          <h3 className="editorial-title text-2xl leading-tight text-ink sm:text-3xl">{event.title}</h3>
          <p className="mt-1 text-sm text-ink/70">Diselenggarakan oleh {event.organizerName}</p>
        </div>

        <dl className="space-y-3 rounded-lg border-2 border-ink bg-paper p-4 text-sm">
          <div>
            <dt className="eyebrow">Jadwal</dt>
            <dd className="font-semibold text-ink">{labelJadwal(event)}</dd>
          </div>
          <div>
            <dt className="eyebrow">Lokasi</dt>
            <dd className="font-semibold text-ink">{event.location}</dd>
          </div>
          <div className="border-t-2 border-dashed border-ink/20 pt-3">
            <dt className="eyebrow">Atas nama</dt>
            <dd className="font-bold text-ink">{profil.name}</dd>
            <dd className="text-ink/70">{keteranganPeserta(profil)}</dd>
            <dd className="break-all text-ink/70">{profil.email}</dd>
          </div>
        </dl>

        <section aria-label="Rincian pembayaran" className="rounded-lg border-2 border-ink p-4 text-sm">
          <p className="eyebrow mb-2">Rincian pembayaran</p>
          <div className="flex items-center justify-between gap-3">
            <span className="flex items-center gap-2 text-ink">
              <Ticket size={16} aria-hidden="true" /> Tiket · 1 orang
            </span>
            <span className="font-semibold tabular-nums text-ink">{harga}</span>
          </div>
          <div className="mt-1.5 flex items-center justify-between gap-3">
            <span className="text-ink/70">Biaya layanan</span>
            <span className="font-semibold text-ink">Gratis</span>
          </div>
          {dipakai && (
            <div className="mt-1.5 flex items-center justify-between gap-3">
              <span className="flex items-center gap-2 text-ink">
                <Tag size={16} aria-hidden="true" /> Voucher {dipakai.kode}
              </span>
              <span className="font-semibold tabular-nums text-ink">
                &minus; {formatRupiah(dipakai.potongan)}
              </span>
            </div>
          )}
          <div className="mt-3 flex items-center justify-between gap-3 border-t-2 border-dashed border-ink/20 pt-3">
            <span className="font-bold text-ink">Total bayar</span>
            <span className="font-editorial text-2xl font-extrabold tabular-nums text-ink">{total}</span>
          </div>
        </section>

        <section aria-label="Kode voucher" className="text-sm">
          {dipakai ? (
            <div className="flex items-center justify-between gap-3 rounded-lg border-2 border-daun bg-daun/10 p-3">
              <span className="flex items-center gap-2 font-bold text-ink">
                <Tag size={16} aria-hidden="true" />
                Voucher {dipakai.kode} dipakai
              </span>
              <button
                type="button"
                onClick={lepasVoucher}
                disabled={memproses}
                className="flex min-h-10 items-center gap-1 rounded-md px-2 text-xs font-bold text-ink/70 underline hover:text-ink disabled:opacity-50"
              >
                <X size={14} aria-hidden="true" /> Lepas
              </button>
            </div>
          ) : (
            <div className="space-y-2">
              <div className="flex items-end gap-2">
                <Input
                  label="Punya kode voucher?"
                  value={kode}
                  onChange={e => setKode(normalisasiKode(e.target.value))}
                  onKeyDown={e => {
                    if (e.key === 'Enter') {
                      e.preventDefault();
                      pakaiVoucher();
                    }
                  }}
                  placeholder="Contoh: MILAD10"
                  autoCapitalize="characters"
                  autoComplete="off"
                  spellCheck={false}
                  disabled={memproses}
                />
                <Button
                  variant="outline"
                  type="button"
                  onClick={pakaiVoucher}
                  loading={memeriksa}
                  disabled={memproses || kode.length === 0}
                  className="shrink-0"
                >
                  Pakai
                </Button>
              </div>
              {galatVoucher
                ? <p className="mading-alert" role="alert">{galatVoucher}</p>
                : <p className="text-xs text-ink/60">Kosongkan saja kalau tidak punya kode.</p>}
            </div>
          )}
        </section>

        <section aria-label="Metode pembayaran" className="text-sm">
          <p className="eyebrow mb-2">Metode pembayaran · dipilih di langkah berikutnya</p>
          {/* Dua kolom sejak layar terkecil: ditumpuk membuat isi dialog
              terlalu panjang di ponsel, padahal keduanya hanya keterangan. */}
          <ul className="grid grid-cols-2 gap-2">
            <li className="flex items-start gap-2 rounded-lg border-2 border-ink/20 p-3">
              <QrCode size={18} className="mt-0.5 shrink-0" aria-hidden="true" />
              <span>
                <span className="block font-bold text-ink">QRIS</span>
                <span className="block text-xs text-ink/70">Semua e-wallet dan m-banking</span>
              </span>
            </li>
            <li className="flex items-start gap-2 rounded-lg border-2 border-ink/20 p-3">
              <Wallet size={18} className="mt-0.5 shrink-0" aria-hidden="true" />
              <span>
                <span className="block font-bold text-ink">GoPay</span>
                <span className="block text-xs text-ink/70">Langsung dari aplikasi Gojek</span>
              </span>
            </li>
          </ul>
        </section>

        <ul className="space-y-2 text-sm text-ink/80">
          <li className="flex gap-2">
            <Clock size={16} className="mt-0.5 shrink-0" aria-hidden="true" />
            <span>
              Kursi Anda ditahan <strong>{BATAS_BAYAR_MENIT} menit</strong> setelah menekan Bayar. Lewat dari itu,
              transaksi batal otomatis dan kursi dilepas.
            </span>
          </li>
          <li className="flex gap-2">
            <Ticket size={16} className="mt-0.5 shrink-0" aria-hidden="true" />
            <span>E-tiket terbit otomatis di menu Tiket begitu pembayaran diterima.</span>
          </li>
          <li className="flex gap-2">
            <ShieldCheck size={16} className="mt-0.5 shrink-0" aria-hidden="true" />
            <span>
              Pendaftaran tidak bisa dibatalkan setelah lunas. Dana kembali penuh jika event dibatalkan atau
              diundur.
            </span>
          </li>
        </ul>

        <label className="flex cursor-pointer items-start gap-3 rounded-lg border-2 border-ink bg-stabilo/30 p-3 text-sm text-ink">
          <input
            type="checkbox"
            checked={setuju}
            onChange={e => setSetuju(e.target.checked)}
            className="mt-0.5 h-5 w-5 shrink-0 accent-pulpen"
          />
          <span>
            Data di atas sudah benar, dan saya menyetujui{' '}
            <Link to="/syarat-ketentuan" target="_blank" className="font-bold underline">Syarat &amp; Ketentuan</Link>{' '}
            serta{' '}
            <Link to="/kebijakan-refund" target="_blank" className="font-bold underline">Kebijakan Refund</Link>.
          </span>
        </label>

        {pesan && <p className="mading-alert" role="alert">{pesan}</p>}
      </div>

      {/* Bar tombol: selalu terlihat di bawah, di luar daerah gulir. */}
      <div className="shrink-0 space-y-2 border-t-2 border-ink/10 bg-white pt-3">
        <div className="flex gap-3">
          <Button variant="outline" className="flex-1" onClick={onBatal} disabled={memproses}>
            Kembali
          </Button>
          <Button
            className="flex-[2]"
            onClick={() => onBayar(dipakai?.kode)}
            loading={memproses}
            disabled={!setuju}
          >
            Bayar {total}
          </Button>
        </div>
        <p className="text-center text-xs text-ink/60">
          {setuju
            ? 'Jendela pembayaran Midtrans akan terbuka setelah Anda menekan Bayar.'
            : 'Centang persetujuan di atas untuk melanjutkan.'}
        </p>
      </div>
    </Modal>
  );
}
