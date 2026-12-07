import { describe, expect, it } from 'vitest';
import { formatKodeBayar, galatEmailPeserta, normalisasiKodeBayar, setoranPerPenerima } from '../bayar-tunai';

describe('formatKodeBayar', () => {
  it('memberi awalan TN dan membagi kode menjadi dua kelompok', () => {
    expect(formatKodeBayar('7F3K9Q2M')).toBe('TN-7F3K-9Q2M');
  });
});

describe('normalisasiKodeBayar', () => {
  it('menerima bentuk cetak, huruf kecil, spasi, dan tanpa awalan', () => {
    expect(normalisasiKodeBayar('TN-7F3K-9Q2M')).toBe('7F3K9Q2M');
    expect(normalisasiKodeBayar('tn 7f3k-9q2m')).toBe('7F3K9Q2M');
    expect(normalisasiKodeBayar(' 7F3K 9Q2M ')).toBe('7F3K9Q2M');
  });

  it('bolak-balik dengan formatKodeBayar', () => {
    expect(normalisasiKodeBayar(formatKodeBayar('ABCDEFGH'))).toBe('ABCDEFGH');
  });

  it('menolak kode tiket supaya tiket tidak terbaca sebagai kode bayar', () => {
    expect(normalisasiKodeBayar('KH-7F3K-9Q2M')).toBeNull();
  });

  it('tidak membuang TN yang memang bagian dari kode', () => {
    expect(normalisasiKodeBayar('TN7F3K9Q')).toBe('TN7F3K9Q');
  });

  it('menolak huruf yang mudah tertukar dan panjang yang salah', () => {
    expect(normalisasiKodeBayar('TN-7F3K-9Q2O')).toBeNull();
    expect(normalisasiKodeBayar('7F3K9Q2')).toBeNull();
    expect(normalisasiKodeBayar('')).toBeNull();
  });
});

describe('galatEmailPeserta', () => {
  it('meminta email diisi dan berformat benar', () => {
    expect(galatEmailPeserta('  ')).toBe('Masukkan email akun peserta.');
    expect(galatEmailPeserta('budi')).toBe('Format email belum benar.');
    expect(galatEmailPeserta(' budi@student.uir.ac.id ')).toBeNull();
  });
});

describe('setoranPerPenerima', () => {
  it('menjumlahkan uang per penerima dan mengurutkan dari yang terbesar', () => {
    const hasil = setoranPerPenerima([
      { penerima: 'Rifqi', penerimaId: 'a', jumlah: 25000 },
      { penerima: 'Bintang', penerimaId: 'b', jumlah: 25000 },
      { penerima: 'Rifqi', penerimaId: 'a', jumlah: 20000 },
    ]);
    expect(hasil).toEqual([
      { penerima: 'Rifqi', jumlahTransaksi: 2, total: 45000 },
      { penerima: 'Bintang', jumlahTransaksi: 1, total: 25000 },
    ]);
  });

  it('memisahkan dua penerima yang namanya sama', () => {
    const hasil = setoranPerPenerima([
      { penerima: 'Andi', penerimaId: 'a', jumlah: 10000 },
      { penerima: 'Andi', penerimaId: 'b', jumlah: 10000 },
    ]);
    expect(hasil).toHaveLength(2);
  });

  it('kosong kalau belum ada pembayaran tunai', () => {
    expect(setoranPerPenerima([])).toEqual([]);
  });
});
