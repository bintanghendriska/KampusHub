import { describe, expect, it } from 'vitest';
import { aksesEvent, galatEmailPetugas, labelTugas, masihBertugas } from '../petugas';
import type { TugasPetugas } from '../../types';

const SELESAI = '2026-12-10T05:00:00.000Z';
const jam = (n: number) => new Date(SELESAI).getTime() + n * 60 * 60 * 1000;

const tugas = (sebagian: Partial<TugasPetugas> = {}): TugasPetugas => ({
  eventId: 'ev-1',
  judul: 'Seminar',
  mulai: '2026-12-10T02:00:00.000Z',
  selesai: SELESAI,
  lokasi: 'Aula',
  penyelenggara: 'BEM',
  tugasCheckIn: true,
  tugasKasir: false,
  ...sebagian,
});

const event = { id: 'ev-1', organizerId: 'panitia-1' };

describe('masihBertugas', () => {
  it('masih berlaku sampai tepat 1 jam setelah acara selesai', () => {
    expect(masihBertugas(SELESAI, jam(0))).toBe(true);
    expect(masihBertugas(SELESAI, jam(1))).toBe(true);
  });

  it('berakhir setelah lewat 1 jam dari acara selesai', () => {
    expect(masihBertugas(SELESAI, jam(1) + 1)).toBe(false);
  });
});

describe('labelTugas', () => {
  it('menyebut tugas yang dipilih', () => {
    expect(labelTugas(true, false)).toBe('Check-in');
    expect(labelTugas(false, true)).toBe('Kasir tunai');
    expect(labelTugas(true, true)).toBe('Check-in dan kasir tunai');
  });
});

describe('aksesEvent', () => {
  it('penyelenggara dan admin boleh keduanya tanpa menjadi petugas', () => {
    expect(aksesEvent({ uid: 'panitia-1', role: 'panitia' }, event, [], jam(0)))
      .toEqual({ checkIn: true, kasir: true, sebagaiPetugas: false });
    expect(aksesEvent({ uid: 'admin-1', role: 'admin' }, event, [], jam(0)))
      .toEqual({ checkIn: true, kasir: true, sebagaiPetugas: false });
  });

  it('panitia event lain tidak punya akses tanpa tugas', () => {
    expect(aksesEvent({ uid: 'panitia-2', role: 'panitia' }, event, [], jam(0)))
      .toEqual({ checkIn: false, kasir: false, sebagaiPetugas: false });
  });

  it('petugas hanya mendapat tugas yang diberikan', () => {
    expect(aksesEvent({ uid: 'mhs-1', role: 'mahasiswa' }, event, [tugas()], jam(0)))
      .toEqual({ checkIn: true, kasir: false, sebagaiPetugas: true });
    expect(aksesEvent({ uid: 'mhs-1', role: 'mahasiswa' }, event, [tugas({ tugasCheckIn: false, tugasKasir: true })], jam(0)))
      .toEqual({ checkIn: false, kasir: true, sebagaiPetugas: true });
  });

  it('tugas di event lain tidak berlaku', () => {
    expect(aksesEvent({ uid: 'mhs-1', role: 'mahasiswa' }, event, [tugas({ eventId: 'ev-2' })], jam(0)).checkIn).toBe(false);
  });

  it('tugas berakhir 1 jam setelah acara selesai', () => {
    expect(aksesEvent({ uid: 'mhs-1', role: 'mahasiswa' }, event, [tugas()], jam(2)).checkIn).toBe(false);
  });

  it('tanpa akun tidak ada akses', () => {
    expect(aksesEvent(null, event, [tugas()], jam(0)).checkIn).toBe(false);
  });
});

describe('galatEmailPetugas', () => {
  it('menolak isian kosong dan format salah', () => {
    expect(galatEmailPetugas('  ')).toMatch(/Masukkan email/);
    expect(galatEmailPetugas('budi@')).toMatch(/Format email/);
  });

  it('menerima email biasa', () => {
    expect(galatEmailPetugas(' budi@student.uir.ac.id ')).toBeNull();
  });
});
