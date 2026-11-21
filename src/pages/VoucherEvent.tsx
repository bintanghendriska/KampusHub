/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { useEffect, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { Power, Tag, Ticket, Trash2, Users } from 'lucide-react';
import { Button } from '../components/ui/Button';
import { Input } from '../components/ui/Input';
import { BackButton } from '../components/ui/BackButton';
import { useAuth } from '../contexts/AuthContext';
import { eventService } from '../services/eventService';
import { voucherService } from '../services/voucherService';
import { Event, Voucher } from '../types';
import { eventBerbayar, formatRupiah } from '../lib/pembayaran';
import {
  galatKode,
  galatPotongan,
  labelStatusVoucher,
  normalisasiKode,
  potonganMaksimal,
  sisaKuota,
  statusVoucher,
  totalSetelahPotongan,
} from '../lib/voucher';
import { usePageTitle } from '../lib/usePageTitle';
import { useKembali } from '../lib/useKembali';
import { dariInputLokal } from '../lib/waktu-lokal';

const WARNA_STATUS: Record<string, string> = {
  berlaku: 'bg-daun/20 border-daun',
  nonaktif: 'bg-ink/10 border-ink/30',
  kedaluwarsa: 'bg-ink/10 border-ink/30',
  habis: 'bg-stabilo/40 border-ink',
};

/**
 * Kelola voucher potongan harga sebuah event berbayar. Dibuka penyelenggara
 * event itu atau admin; policy "kelola voucher event sendiri" (migrasi 19)
 * yang benar-benar menegakkannya, halaman ini hanya menyembunyikan tombolnya.
 *
 * Voucher tidak pernah mengubah harga event, jadi event yang sudah punya
 * peserta berbayar tetap bisa diberi voucher. Peserta yang sudah telanjur
 * membayar harga penuh tidak terpengaruh sama sekali.
 */
export function VoucherEvent() {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const kembali = useKembali(id ? `/event/${id}` : '/dashboard');
  const { profile } = useAuth();
  usePageTitle('Voucher Event');

  const [event, setEvent] = useState<Event | null>(null);
  const [daftar, setDaftar] = useState<Voucher[]>([]);
  const [loading, setLoading] = useState(true);
  const [menyimpan, setMenyimpan] = useState(false);
  const [pesan, setPesan] = useState('');

  const [kode, setKode] = useState('');
  const [potongan, setPotongan] = useState('');
  const [kuota, setKuota] = useState('');
  const [berlakuSampai, setBerlakuSampai] = useState('');

  useEffect(() => {
    if (!id || !profile) return;
    let batal = false;

    const muat = async () => {
      const e = await eventService.getEventById(id);
      if (batal) return;
      if (!e) {
        setLoading(false);
        return;
      }
      if (profile.role !== 'admin' && profile.uid !== e.organizerId) {
        navigate('/');
        return;
      }
      setEvent(e);
      setDaftar(await voucherService.untukEvent(id));
      if (!batal) setLoading(false);
    };

    muat();
    return () => { batal = true; };
  }, [id, profile, navigate]);

  const segarkan = async () => {
    if (id) setDaftar(await voucherService.untukEvent(id));
  };

  const harga = event?.harga ?? 0;

  const simpan = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!id || !event || !profile) return;

    const salahKode = galatKode(kode);
    if (salahKode) {
      setPesan(salahKode);
      return;
    }
    const nilai = Number(potongan);
    const salahPotongan = galatPotongan(nilai, harga);
    if (salahPotongan) {
      setPesan(salahPotongan);
      return;
    }

    setMenyimpan(true);
    setPesan('');
    try {
      await voucherService.buat({
        kode,
        eventId: id,
        potongan: nilai,
        kuota: kuota ? Number(kuota) : undefined,
        berlakuSampai: berlakuSampai ? dariInputLokal(berlakuSampai) : undefined,
        dibuatOleh: profile.uid,
      });
      setKode('');
      setPotongan('');
      setKuota('');
      setBerlakuSampai('');
      await segarkan();
    } catch (err) {
      setPesan(err instanceof Error ? err.message : 'Gagal menyimpan voucher.');
    } finally {
      setMenyimpan(false);
    }
  };

  const ubahAktif = async (v: Voucher) => {
    setPesan('');
    try {
      await voucherService.setAktif(v.kode, !v.aktif);
      await segarkan();
    } catch (err) {
      setPesan(err instanceof Error ? err.message : 'Gagal mengubah voucher.');
    }
  };

  const hapus = async (v: Voucher) => {
    setPesan('');
    try {
      await voucherService.hapus(v.kode);
      await segarkan();
    } catch (err) {
      setPesan(err instanceof Error ? err.message : 'Gagal menghapus voucher.');
    }
  };

  if (loading) {
    return <p className="mx-auto max-w-3xl p-6 text-ink/70">Memuat voucher...</p>;
  }

  if (!event) {
    return <p className="mx-auto max-w-3xl p-6 mading-alert">Event tidak ditemukan.</p>;
  }

  if (!eventBerbayar(event)) {
    return (
      <div className="mx-auto max-w-3xl space-y-4 p-4 sm:p-6">
        <div className="flex items-center gap-3">
          <BackButton onClick={kembali} />
          <h2 className="editorial-title text-2xl text-ink">Voucher</h2>
        </div>
        <p className="mading-note">
          Event ini gratis, jadi tidak memerlukan voucher. Voucher hanya berlaku untuk event berbayar.
        </p>
      </div>
    );
  }

  const terpakaiSemua = daftar.reduce((jumlah, v) => jumlah + v.terpakai, 0);
  const jumlahBerlaku = daftar.filter(v => statusVoucher(v) === 'berlaku').length;
  const maksimal = potonganMaksimal(harga);

  return (
    <div className="mx-auto max-w-3xl space-y-6 p-4 sm:p-6">
      <div className="flex items-center gap-3">
        <BackButton onClick={kembali} />
        <div>
          <p className="eyebrow">Voucher potongan harga</p>
          <h2 className="editorial-title text-2xl text-ink sm:text-3xl">{event.title}</h2>
        </div>
      </div>

      <dl className="grid grid-cols-2 gap-3 sm:grid-cols-3">
        {[
          { ikon: <Ticket size={18} />, label: 'Harga tiket', nilai: formatRupiah(harga) },
          { ikon: <Tag size={18} />, label: 'Voucher berlaku', nilai: String(jumlahBerlaku) },
          { ikon: <Users size={18} />, label: 'Sudah dipakai', nilai: `${terpakaiSemua} kali` },
        ].map(k => (
          <div key={k.label} className="mading-card p-4">
            <div className="mb-3 grid h-9 w-9 place-items-center rounded-lg border-2 border-ink bg-stabilo text-ink">
              {k.ikon}
            </div>
            <dd className="font-editorial text-2xl font-extrabold leading-none text-ink">{k.nilai}</dd>
            <dt className="eyebrow mt-2">{k.label}</dt>
          </div>
        ))}
      </dl>

      <p className="mading-note">
        Voucher tidak mengubah harga event, hanya memotong tagihan saat peserta membayar. Peserta yang sudah
        telanjur membayar harga penuh tidak terpengaruh. Potongan paling banyak {formatRupiah(maksimal)},
        supaya sisa bayarnya tidak nol.
      </p>

      <form onSubmit={simpan} className="mading-card space-y-4 p-4 sm:p-6">
        <h3 className="editorial-title text-xl text-ink">Buat voucher baru</h3>

        <div className="grid gap-4 sm:grid-cols-2">
          <Input
            label="Kode"
            value={kode}
            onChange={e => setKode(normalisasiKode(e.target.value))}
            placeholder="Contoh: MILAD10"
            autoCapitalize="characters"
            autoComplete="off"
            spellCheck={false}
            required
          />
          <Input
            label="Potongan (Rp)"
            type="number"
            inputMode="numeric"
            min={1000}
            max={maksimal}
            step={500}
            value={potongan}
            onChange={e => setPotongan(e.target.value)}
            placeholder={`1000 sampai ${maksimal}`}
            required
          />
          <Input
            label="Kuota pemakaian"
            type="number"
            inputMode="numeric"
            min={1}
            value={kuota}
            onChange={e => setKuota(e.target.value)}
            placeholder="Kosongkan kalau tanpa batas"
          />
          <Input
            label="Berlaku sampai"
            type="datetime-local"
            value={berlakuSampai}
            onChange={e => setBerlakuSampai(e.target.value)}
          />
        </div>

        {potongan && !galatPotongan(Number(potongan), harga) && (
          <p className="text-sm text-ink/70">
            Peserta yang memakai kode ini membayar{' '}
            <strong className="text-ink">{formatRupiah(totalSetelahPotongan(harga, Number(potongan)))}</strong>{' '}
            dari {formatRupiah(harga)}.
          </p>
        )}

        {pesan && <p className="mading-alert" role="alert">{pesan}</p>}

        <Button type="submit" loading={menyimpan}>Simpan Voucher</Button>
      </form>

      <section className="space-y-3">
        <h3 className="editorial-title text-xl text-ink">Daftar voucher</h3>

        {daftar.length === 0 ? (
          <div className="mading-card space-y-3 p-6 text-center">
            <div className="mx-auto grid h-12 w-12 -rotate-6 place-items-center rounded-lg border-2 border-ink bg-stabilo shadow-sticker">
              <Tag size={22} className="text-ink" />
            </div>
            <p className="text-ink/70">Belum ada voucher untuk event ini.</p>
          </div>
        ) : (
          <ul className="space-y-3">
            {daftar.map(v => {
              const status = statusVoucher(v);
              const sisa = sisaKuota(v);
              return (
                <li key={v.kode} className={`mading-card space-y-3 p-4 ${WARNA_STATUS[status] ?? ''}`}>
                  <div className="flex flex-wrap items-start justify-between gap-3">
                    <div>
                      <p className="stamp text-base font-bold text-ink">{v.kode}</p>
                      <p className="text-sm text-ink/80">
                        Potong {formatRupiah(v.potongan)}, peserta bayar{' '}
                        {formatRupiah(totalSetelahPotongan(harga, v.potongan))}
                      </p>
                    </div>
                    <span className="sticker">{labelStatusVoucher(status)}</span>
                  </div>

                  <dl className="grid grid-cols-2 gap-3 text-sm sm:grid-cols-3">
                    <div>
                      <dt className="eyebrow">Dipakai</dt>
                      <dd className="text-ink">{v.terpakai} kali</dd>
                    </div>
                    <div>
                      <dt className="eyebrow">Sisa kuota</dt>
                      <dd className="text-ink">{sisa === null ? 'Tanpa batas' : sisa}</dd>
                    </div>
                    <div>
                      <dt className="eyebrow">Berlaku sampai</dt>
                      <dd className="text-ink">
                        {v.berlakuSampai
                          ? new Date(v.berlakuSampai).toLocaleString('id-ID', {
                              day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit',
                            })
                          : 'Sampai pendaftaran ditutup'}
                      </dd>
                    </div>
                  </dl>

                  <div className="flex flex-wrap gap-2">
                    <Button variant="outline" size="sm" onClick={() => ubahAktif(v)}>
                      <Power size={14} className="mr-1.5" />
                      {v.aktif ? 'Matikan' : 'Nyalakan'}
                    </Button>
                    {v.terpakai === 0 && (
                      <Button variant="outline" size="sm" onClick={() => hapus(v)}>
                        <Trash2 size={14} className="mr-1.5" />
                        Hapus
                      </Button>
                    )}
                  </div>

                  {v.terpakai > 0 && (
                    <p className="text-xs text-ink/60">
                      Sudah dipakai {v.terpakai} peserta, jadi hanya bisa dimatikan supaya catatannya tetap ada.
                    </p>
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </section>
    </div>
  );
}
