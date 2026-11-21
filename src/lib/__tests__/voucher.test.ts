import { describe, expect, it } from 'vitest';
import {
  galatKode,
  galatPotongan,
  labelStatusVoucher,
  normalisasiKode,
  potonganEfektif,
  potonganMaksimal,
  sisaKuota,
  statusVoucher,
  totalSetelahPotongan,
} from '../voucher';
import { Voucher } from '../../types';

const HARGA = 40000;

function buatVoucher(ubah: Partial<Voucher> = {}): Voucher {
  return {
    kode: 'MILAD10',
    eventId: 'e1',
    potongan: 10000,
    aktif: true,
    createdAt: '2026-11-21T00:00:00.000Z',
    terpakai: 0,
    ...ubah,
  };
}

describe('normalisasiKode', () => {
  it('membuang pemisah dan mengubah ke huruf besar', () => {
    expect(normalisasiKode('milad-10')).toBe('MILAD10');
    expect(normalisasiKode('  milad 10 ')).toBe('MILAD10');
    expect(normalisasiKode('MILAD_10')).toBe('MILAD10');
  });

  it('mengembalikan string kosong untuk masukan tanpa huruf dan angka', () => {
    expect(normalisasiKode('---')).toBe('');
  });
});

describe('galatKode', () => {
  it('menerima kode yang bentuknya benar', () => {
    expect(galatKode('MILAD10')).toBeNull();
    expect(galatKode('milad-10')).toBeNull();
  });

  it('menolak kode kosong dan terlalu pendek', () => {
    expect(galatKode('')).toContain('belum diisi');
    expect(galatKode('AB')).toContain('minimal');
  });

  it('menolak kode yang terlalu panjang', () => {
    expect(galatKode('A'.repeat(21))).toContain('maksimal');
  });
});

describe('potonganEfektif', () => {
  it('memakai potongan apa adanya selama masih menyisakan batas minimal', () => {
    expect(potonganEfektif(10000, HARGA)).toBe(10000);
    expect(potonganEfektif(39000, HARGA)).toBe(39000);
  });

  it('memotong potongan yang melebihi harga dikurangi sisa minimal', () => {
    expect(potonganEfektif(50000, HARGA)).toBe(39000);
  });

  it('tidak pernah negatif', () => {
    expect(potonganEfektif(5000, 500)).toBe(0);
  });
});

describe('totalSetelahPotongan', () => {
  it('menghitung sisa bayar', () => {
    expect(totalSetelahPotongan(HARGA, 10000)).toBe(30000);
  });

  it('tidak pernah di bawah sisa bayar minimal', () => {
    expect(totalSetelahPotongan(HARGA, 999999)).toBe(1000);
  });
});

describe('galatPotongan', () => {
  it('menerima potongan yang wajar', () => {
    expect(galatPotongan(10000, HARGA)).toBeNull();
    expect(galatPotongan(potonganMaksimal(HARGA), HARGA)).toBeNull();
  });

  it('menolak potongan di bawah minimal', () => {
    expect(galatPotongan(500, HARGA)).toContain('minimal');
  });

  it('menolak potongan yang membuat tagihan di bawah Rp 1.000', () => {
    expect(galatPotongan(39500, HARGA)).toContain('paling banyak');
  });

  it('menolak voucher untuk event gratis', () => {
    expect(galatPotongan(10000, 0)).toContain('gratis');
  });

  it('menolak event yang harganya terlalu kecil untuk diberi voucher', () => {
    expect(galatPotongan(1000, 1500)).toContain('terlalu kecil');
  });
});

describe('sisaKuota', () => {
  it('mengembalikan null untuk voucher tanpa batas', () => {
    expect(sisaKuota({ kuota: undefined, terpakai: 3 })).toBeNull();
  });

  it('menghitung sisa dan tidak pernah negatif', () => {
    expect(sisaKuota({ kuota: 10, terpakai: 4 })).toBe(6);
    expect(sisaKuota({ kuota: 2, terpakai: 5 })).toBe(0);
  });
});

describe('statusVoucher', () => {
  const sekarang = new Date('2026-11-21T10:00:00.000Z').getTime();

  it('berlaku saat aktif, belum lewat, dan kuota masih ada', () => {
    expect(statusVoucher(buatVoucher({ kuota: 10, terpakai: 1 }), sekarang)).toBe('berlaku');
  });

  it('nonaktif lebih diutamakan daripada alasan lain', () => {
    const v = buatVoucher({ aktif: false, kuota: 1, terpakai: 5 });
    expect(statusVoucher(v, sekarang)).toBe('nonaktif');
  });

  it('kedaluwarsa setelah masa berlakunya lewat', () => {
    const v = buatVoucher({ berlakuSampai: '2026-11-20T00:00:00.000Z' });
    expect(statusVoucher(v, sekarang)).toBe('kedaluwarsa');
  });

  it('habis saat kuota terpakai semua', () => {
    expect(statusVoucher(buatVoucher({ kuota: 3, terpakai: 3 }), sekarang)).toBe('habis');
  });

  it('voucher tanpa kuota tidak pernah habis', () => {
    expect(statusVoucher(buatVoucher({ terpakai: 999 }), sekarang)).toBe('berlaku');
  });
});

describe('labelStatusVoucher', () => {
  it('memberi keterangan untuk setiap keadaan', () => {
    expect(labelStatusVoucher('berlaku')).toBe('Berlaku');
    expect(labelStatusVoucher('nonaktif')).toBe('Dimatikan');
    expect(labelStatusVoucher('kedaluwarsa')).toBe('Kedaluwarsa');
    expect(labelStatusVoucher('habis')).toBe('Kuota habis');
  });
});
