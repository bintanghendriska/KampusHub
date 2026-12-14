/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { FormEvent, useCallback, useEffect, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { Banknote, Pencil, ScanLine, UserMinus, Users } from 'lucide-react';
import { Button } from '../components/ui/Button';
import { Input } from '../components/ui/Input';
import { BackButton } from '../components/ui/BackButton';
import { useAuth } from '../contexts/AuthContext';
import { eventService } from '../services/eventService';
import { petugasService } from '../services/petugasService';
import { Event, PetugasEvent } from '../types';
import { eventBerbayar } from '../lib/pembayaran';
import { MAKS_PETUGAS, galatEmailPetugas, labelTugas, masihBertugas } from '../lib/petugas';
import { rentangEvent } from '../lib/event-phase';
import { usePageTitle } from '../lib/usePageTitle';
import { useKembali } from '../lib/useKembali';

/**
 * Tim Petugas satu event. Penyelenggara menambahkan akun lain sebagai
 * petugas check-in atau kasir tunai, supaya pemindaian di hari acara tidak
 * bergantung pada satu akun. Kewenangannya diperiksa fungsi database
 * (migrasi 23); halaman ini hanya menyembunyikan tombolnya.
 */
export function TimPetugas() {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const kembali = useKembali(id ? `/event/${id}` : '/dashboard');
  const { profile } = useAuth();
  usePageTitle('Tim Petugas');

  const [event, setEvent] = useState<Event | null>(null);
  const [daftar, setDaftar] = useState<PetugasEvent[]>([]);
  const [loading, setLoading] = useState(true);

  const [email, setEmail] = useState('');
  const [checkIn, setCheckIn] = useState(true);
  const [kasir, setKasir] = useState(false);
  const [menyimpan, setMenyimpan] = useState(false);
  const [pesan, setPesan] = useState('');
  const [sukses, setSukses] = useState('');
  const [mencabut, setMencabut] = useState<string | null>(null);
  const [konfirmasiCabut, setKonfirmasiCabut] = useState<string | null>(null);

  const muatDaftar = useCallback(async (eventId: string) => {
    setDaftar(await petugasService.daftar(eventId));
  }, []);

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
      try {
        await muatDaftar(id);
      } catch (err) {
        setPesan(err instanceof Error ? err.message : 'Gagal memuat daftar petugas.');
      }
      if (!batal) setLoading(false);
    };
    void muat();
    return () => { batal = true; };
  }, [id, profile, navigate, muatDaftar]);

  const berbayar = event ? eventBerbayar(event) : false;

  const simpan = async (e: FormEvent) => {
    e.preventDefault();
    if (!event) return;
    setSukses('');
    const salah = galatEmailPetugas(email);
    if (salah) {
      setPesan(salah);
      return;
    }
    if (!checkIn && !kasir) {
      setPesan('Pilih minimal satu tugas.');
      return;
    }
    setMenyimpan(true);
    setPesan('');
    try {
      const h = await petugasService.simpan(event.id, email, { checkIn, kasir: berbayar && kasir });
      setSukses(
        h.baru
          ? `${h.nama || 'Akun itu'} sekarang petugas ${labelTugas(checkIn, berbayar && kasir).toLowerCase()}.`
          : `Tugas ${h.nama || 'petugas itu'} diubah menjadi ${labelTugas(checkIn, berbayar && kasir).toLowerCase()}.`,
      );
      setEmail('');
      setCheckIn(true);
      setKasir(false);
      await muatDaftar(event.id);
    } catch (err) {
      setPesan(err instanceof Error ? err.message : 'Gagal menyimpan petugas.');
    } finally {
      setMenyimpan(false);
    }
  };

  const ubah = (p: PetugasEvent) => {
    setEmail(p.email);
    setCheckIn(p.tugasCheckIn);
    setKasir(p.tugasKasir);
    setPesan('');
    setSukses('');
    window.scrollTo({ top: 0, behavior: 'smooth' });
  };

  const cabut = async (p: PetugasEvent) => {
    if (!event) return;
    setMencabut(p.userId);
    setPesan('');
    setSukses('');
    try {
      await petugasService.cabut(event.id, p.userId);
      setSukses(`Tugas ${p.nama || 'petugas itu'} sudah dicabut.`);
      await muatDaftar(event.id);
    } catch (err) {
      setPesan(err instanceof Error ? err.message : 'Gagal mencabut petugas.');
    } finally {
      setMencabut(null);
      setKonfirmasiCabut(null);
    }
  };

  if (loading) {
    return <p className="mx-auto max-w-3xl p-6 text-ink/70">Memuat tim petugas...</p>;
  }

  if (!event) {
    return <p className="mx-auto max-w-3xl p-6 mading-alert">Event tidak ditemukan.</p>;
  }

  const akhirAcara = rentangEvent(event).end;
  const selesai = !masihBertugas(new Date(akhirAcara));
  const bolehTambah = event.status === 'approved' && akhirAcara > Date.now();
  const penuh = daftar.length >= MAKS_PETUGAS;
  const sedangMengubah = daftar.some(p => p.email.toLowerCase() === email.trim().toLowerCase());

  return (
    <div className="mx-auto max-w-3xl space-y-6 p-4 sm:p-6">
      <div className="flex items-center gap-3">
        <BackButton onClick={kembali} />
        <div className="min-w-0">
          <p className="eyebrow">Tim petugas</p>
          <h2 className="editorial-title truncate text-2xl text-ink sm:text-3xl">{event.title}</h2>
        </div>
      </div>

      <div className="mading-note space-y-1">
        <p>
          Petugas membantu di hari acara dengan akunnya sendiri. Akun apa saja boleh, termasuk peserta umum dari luar
          kampus, dan perannya di aplikasi tidak berubah.
        </p>
        <p>
          Petugas tidak bisa mengubah event, melihat riwayat pembayaran, menerbitkan sertifikat, atau menambah petugas
          lain. Tugasnya berakhir sendiri 1 jam setelah acara selesai.
        </p>
      </div>

      {selesai ? (
        <p className="mading-note">Acara ini sudah selesai, jadi semua tugas petugas sudah berakhir.</p>
      ) : !bolehTambah ? (
        <p className="mading-note">
          {event.status !== 'approved'
            ? 'Petugas bisa ditambahkan setelah event disetujui admin.'
            : 'Acara sedang ditutup, jadi petugas baru tidak bisa ditambahkan lagi.'}
        </p>
      ) : (
        <form onSubmit={simpan} className="mading-card space-y-4 p-4 sm:p-6">
          <h3 className="editorial-title text-xl text-ink">
            {sedangMengubah ? 'Ubah tugas petugas' : 'Tambah petugas'}
          </h3>

          <Input
            label="Email akun KampusHub"
            type="email"
            inputMode="email"
            autoComplete="off"
            value={email}
            onChange={e => setEmail(e.target.value)}
            placeholder="nama@student.uir.ac.id"
            required
          />

          <fieldset className="space-y-2">
            <legend className="mb-2 text-sm font-bold text-ink">Tugas</legend>
            <label className="flex cursor-pointer items-start gap-3 rounded-lg border-2 border-ink bg-paper p-3 text-sm text-ink">
              <input
                type="checkbox"
                checked={checkIn}
                onChange={e => setCheckIn(e.target.checked)}
                className="mt-0.5 h-5 w-5 shrink-0 accent-pulpen"
              />
              <span>
                <span className="flex items-center gap-1.5 font-bold"><ScanLine size={16} /> Check-in</span>
                <span className="block text-ink/70">Memindai QR tiket, mengetik kode tiket, dan check-in manual. Di event wajib check-out, juga membuka layar check-out dan mencatat check-out.</span>
              </span>
            </label>
            {berbayar && (
              <label className="flex cursor-pointer items-start gap-3 rounded-lg border-2 border-ink bg-paper p-3 text-sm text-ink">
                <input
                  type="checkbox"
                  checked={kasir}
                  onChange={e => setKasir(e.target.checked)}
                  className="mt-0.5 h-5 w-5 shrink-0 accent-pulpen"
                />
                <span>
                  <span className="flex items-center gap-1.5 font-bold"><Banknote size={16} /> Kasir tunai</span>
                  <span className="block text-ink/70">
                    Menerima uang dan kode bayar tunai. Petugas hanya melihat rekap uang yang ia terima sendiri.
                  </span>
                </span>
              </label>
            )}
          </fieldset>

          {pesan && <p className="mading-alert" role="alert">{pesan}</p>}
          {sukses && <p className="rounded-lg border-2 border-ink bg-daun/30 p-3 text-sm font-semibold text-ink" role="status">{sukses}</p>}

          <div className="flex flex-wrap items-center gap-3">
            <Button type="submit" loading={menyimpan} disabled={penuh && !sedangMengubah}>
              {sedangMengubah ? 'Simpan Perubahan' : 'Tambah Petugas'}
            </Button>
            {sedangMengubah && (
              <Button type="button" variant="ghost" onClick={() => { setEmail(''); setCheckIn(true); setKasir(false); }}>
                Batal
              </Button>
            )}
            {penuh && !sedangMengubah && (
              <span className="text-sm text-ink/70">Sudah {MAKS_PETUGAS} petugas, batas untuk satu event.</span>
            )}
          </div>
        </form>
      )}

      {/* Pesan galat dan sukses tetap terlihat saat formulir disembunyikan. */}
      {!bolehTambah && pesan && <p className="mading-alert" role="alert">{pesan}</p>}
      {!bolehTambah && sukses && <p className="rounded-lg border-2 border-ink bg-daun/30 p-3 text-sm font-semibold text-ink" role="status">{sukses}</p>}

      <section className="space-y-3" aria-labelledby="judul-daftar-petugas">
        <div className="flex items-baseline justify-between gap-3">
          <h3 id="judul-daftar-petugas" className="editorial-title text-xl text-ink">Daftar petugas</h3>
          <span className="stamp tabular-nums text-ink">{daftar.length}/{MAKS_PETUGAS}</span>
        </div>

        {daftar.length === 0 ? (
          <div className="mading-card space-y-3 p-6 text-center">
            <div className="mx-auto grid h-12 w-12 -rotate-6 place-items-center rounded-lg border-2 border-ink bg-stabilo shadow-sticker">
              <Users size={22} className="text-ink" />
            </div>
            <p className="text-ink/70">Belum ada petugas. Tambahkan lewat email akunnya.</p>
          </div>
        ) : (
          <ul className="space-y-3">
            {daftar.map(p => (
              <li key={p.userId} className="mading-card space-y-3 p-4">
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div className="min-w-0">
                    <p className="truncate font-bold text-ink">{p.nama || 'Tanpa nama'}</p>
                    <p className="truncate text-sm text-ink/70">{p.email}</p>
                    {p.jenisPeserta === 'umum' && <p className="stamp mt-1 text-ink/60">Peserta umum</p>}
                  </div>
                  <span className="sticker">{labelTugas(p.tugasCheckIn, p.tugasKasir)}</span>
                </div>

                <p className="text-sm text-ink/70">
                  {p.tugasCheckIn ? `Mencatat ${p.jumlahCheckIn} kehadiran.` : 'Tidak bertugas check-in.'}
                </p>

                {!selesai && (
                  konfirmasiCabut === p.userId ? (
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="text-sm font-semibold text-ink">Cabut tugas {p.nama || 'petugas ini'}?</span>
                      <Button size="sm" variant="ghost" onClick={() => setKonfirmasiCabut(null)} disabled={mencabut === p.userId}>
                        Batal
                      </Button>
                      <Button size="sm" variant="outline" loading={mencabut === p.userId} onClick={() => cabut(p)}>
                        Ya, cabut
                      </Button>
                    </div>
                  ) : (
                    <div className="flex flex-wrap gap-2">
                      {bolehTambah && (
                        <Button size="sm" variant="outline" onClick={() => ubah(p)}>
                          <Pencil size={14} className="mr-1.5" />
                          Ubah Tugas
                        </Button>
                      )}
                      <Button size="sm" variant="outline" onClick={() => setKonfirmasiCabut(p.userId)}>
                        <UserMinus size={14} className="mr-1.5" />
                        Cabut
                      </Button>
                    </div>
                  )
                )}
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
