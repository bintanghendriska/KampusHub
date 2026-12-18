import { describe, expect, it } from 'vitest';
import {
  BUKA_SEBELUM_MULAI_MS,
  JEDA_TIKET_SAMA_MS,
  abaikanPindaiBeruntun,
  CHECK_OUT_SEBELUM_SELESAI_MS,
  TUTUP_SETELAH_SELESAI_MS,
  jamWib,
  jendelaCheckIn,
  labelMetodeCheckIn,
  jendelaCheckOut,
  statusJendelaCheckIn,
  statusJendelaCheckOut,
} from '../check-in';

// 08.00 sampai 11.00 WIB.
const jadwal = { date: '2026-10-10T01:00:00Z', endDate: '2026-10-10T04:00:00Z' };
const mulai = new Date(jadwal.date).getTime();
const selesai = new Date(jadwal.endDate).getTime();

describe('jendelaCheckIn', () => {
  it('dibuka 2 jam sebelum mulai dan pindai ditutup 1 jam setelah selesai', () => {
    // Angka ini harus sama dengan check_in_rsvp di 14_tiket_dan_check_in.sql.
    const { buka, tutupPindai } = jendelaCheckIn(jadwal);
    expect(buka.toISOString()).toBe('2026-10-09T23:00:00.000Z');
    expect(tutupPindai.toISOString()).toBe('2026-10-10T05:00:00.000Z');
  });

  it('memakai perkiraan 4 jam kalau waktu selesai kosong', () => {
    const { tutupPindai } = jendelaCheckIn({ date: jadwal.date });
    expect(tutupPindai.getTime()).toBe(mulai + 4 * 60 * 60 * 1000 + TUTUP_SETELAH_SELESAI_MS);
  });
});

describe('statusJendelaCheckIn', () => {
  it('belum buka sampai tepat 2 jam sebelum acara', () => {
    expect(statusJendelaCheckIn(jadwal, mulai - BUKA_SEBELUM_MULAI_MS - 1)).toBe('belum-buka');
    expect(statusJendelaCheckIn(jadwal, mulai - BUKA_SEBELUM_MULAI_MS)).toBe('buka');
  });

  it('tetap buka selama acara dan sampai satu jam sesudahnya', () => {
    expect(statusJendelaCheckIn(jadwal, mulai)).toBe('buka');
    expect(statusJendelaCheckIn(jadwal, selesai)).toBe('buka');
    expect(statusJendelaCheckIn(jadwal, selesai + TUTUP_SETELAH_SELESAI_MS)).toBe('buka');
  });

  it('menutup pindai setelah batas, tinggal check-in manual', () => {
    expect(statusJendelaCheckIn(jadwal, selesai + TUTUP_SETELAH_SELESAI_MS + 1)).toBe('pindai-ditutup');
  });
});

describe('jendela check-out', () => {
  it('dibuka 2 jam sebelum selesai dan ditutup 1 jam setelahnya', () => {
    // Angka ini harus sama dengan pastikan_jendela_check_out di 26_check_out_2_jam.sql.
    const { buka, tutup } = jendelaCheckOut(jadwal);
    expect(buka.toISOString()).toBe('2026-10-10T02:00:00.000Z');
    expect(tutup.toISOString()).toBe('2026-10-10T05:00:00.000Z');
  });

  it('belum buka selama sebagian besar acara', () => {
    expect(statusJendelaCheckOut(jadwal, mulai)).toBe('belum-buka');
    expect(statusJendelaCheckOut(jadwal, selesai - CHECK_OUT_SEBELUM_SELESAI_MS - 1)).toBe('belum-buka');
    expect(statusJendelaCheckOut(jadwal, selesai - CHECK_OUT_SEBELUM_SELESAI_MS)).toBe('buka');
  });

  it('acara yang lebih pendek dari 2 jam: baru dibuka saat acara mulai', () => {
    const pendek = { date: jadwal.date, endDate: '2026-10-10T02:00:00Z' };
    expect(jendelaCheckOut(pendek).buka.toISOString()).toBe(jadwal.date.replace('Z', '.000Z'));
    expect(statusJendelaCheckOut(pendek, mulai - 1)).toBe('belum-buka');
  });

  it('ditutup setelah batas, tinggal check-out manual', () => {
    expect(statusJendelaCheckOut(jadwal, selesai + TUTUP_SETELAH_SELESAI_MS)).toBe('buka');
    expect(statusJendelaCheckOut(jadwal, selesai + TUTUP_SETELAH_SELESAI_MS + 1)).toBe('pindai-ditutup');
  });
});

describe('labelMetodeCheckIn', () => {
  it('menamai ketiga cara check-in', () => {
    expect(labelMetodeCheckIn('qr')).toBe('Pindai QR');
    expect(labelMetodeCheckIn('kode')).toBe('Ketik kode');
    expect(labelMetodeCheckIn('manual')).toBe('Manual');
    expect(labelMetodeCheckIn('layar')).toBe('QR layar');
  });

  it('memakai label umum untuk check-in sebelum migrasi 14', () => {
    expect(labelMetodeCheckIn(undefined)).toBe('Check-in');
  });
});

describe('jamWib', () => {
  it('menampilkan jam di zona Asia/Jakarta, apa pun zona komputernya', () => {
    expect(jamWib('2026-10-10T01:15:00Z')).toBe('08.15');
    expect(jamWib(new Date('2026-10-10T16:05:00Z'))).toBe('23.05');
  });
});

describe('abaikanPindaiBeruntun', () => {
  const t0 = 1_000_000;
  const terakhir = { kunci: 'masuk:7F3K9Q2M', waktu: t0 };

  it('memproses pindai pertama', () => {
    expect(abaikanPindaiBeruntun(null, 'masuk:7F3K9Q2M', t0)).toBe(false);
  });

  it('mengabaikan tiket yang sama selama masih di depan kamera', () => {
    expect(abaikanPindaiBeruntun(terakhir, 'masuk:7F3K9Q2M', t0 + 500)).toBe(true);
    expect(abaikanPindaiBeruntun(terakhir, 'masuk:7F3K9Q2M', t0 + JEDA_TIKET_SAMA_MS - 1)).toBe(true);
  });

  it('memproses lagi tiket yang sama setelah jeda lewat, supaya pemakaian ulang tetap ketahuan', () => {
    expect(abaikanPindaiBeruntun(terakhir, 'masuk:7F3K9Q2M', t0 + JEDA_TIKET_SAMA_MS)).toBe(false);
  });

  it('langsung memproses tiket lain', () => {
    expect(abaikanPindaiBeruntun(terakhir, 'masuk:AB2CD3EF', t0 + 100)).toBe(false);
  });

  it('membedakan check-in dan check-out untuk tiket yang sama', () => {
    expect(abaikanPindaiBeruntun(terakhir, 'keluar:7F3K9Q2M', t0 + 100)).toBe(false);
  });
});
