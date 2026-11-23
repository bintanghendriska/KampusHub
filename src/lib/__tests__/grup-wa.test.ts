import { describe, expect, it } from 'vitest';
import {
  POLA_TAUTAN_GRUP,
  galatCatatanGrup,
  galatTautanGrup,
  kodeUndangan,
  normalisasiTautanGrup,
} from '../grup-wa';

const TAUTAN = 'https://chat.whatsapp.com/HxK9mQ2pLv4RtZ7nAs3Bd1';

describe('normalisasiTautanGrup', () => {
  it('membiarkan tautan yang sudah benar', () => {
    expect(normalisasiTautanGrup(TAUTAN)).toBe(TAUTAN);
  });

  it('membuang spasi di ujung', () => {
    expect(normalisasiTautanGrup(`  ${TAUTAN}  `)).toBe(TAUTAN);
  });

  it('membuang parameter pelacak yang ikut tersalin dari WhatsApp', () => {
    expect(normalisasiTautanGrup(`${TAUTAN}?mode=ac_t`)).toBe(TAUTAN);
    expect(normalisasiTautanGrup(`${TAUTAN}#bagian`)).toBe(TAUTAN);
  });

  it('menaikkan http menjadi https', () => {
    expect(normalisasiTautanGrup('http://chat.whatsapp.com/HxK9mQ2pLv4RtZ7nAs3Bd1')).toBe(TAUTAN);
  });

  it('membuang awalan www dan garis miring di ujung', () => {
    expect(normalisasiTautanGrup('https://www.chat.whatsapp.com/HxK9mQ2pLv4RtZ7nAs3Bd1/')).toBe(TAUTAN);
  });

  it('menambahkan https kalau panitia menempel tanpa skema', () => {
    expect(normalisasiTautanGrup('chat.whatsapp.com/HxK9mQ2pLv4RtZ7nAs3Bd1')).toBe(TAUTAN);
  });

  it('mengembalikan string kosong untuk masukan kosong', () => {
    expect(normalisasiTautanGrup('   ')).toBe('');
  });
});

describe('galatTautanGrup', () => {
  it('menerima kedua bentuk tautan undangan WhatsApp', () => {
    expect(galatTautanGrup(TAUTAN)).toBeNull();
    expect(galatTautanGrup('https://chat.whatsapp.com/invite/HxK9mQ2pLv4RtZ7n')).toBeNull();
  });

  it('menolak tautan kosong', () => {
    expect(galatTautanGrup('')).toContain('belum diisi');
  });

  it('menolak tautan di luar WhatsApp', () => {
    expect(galatTautanGrup('https://t.me/grupkampus')).toContain('undangan grup WhatsApp');
    expect(galatTautanGrup('https://example.com/HxK9mQ2pLv4RtZ7n')).toContain('undangan grup WhatsApp');
  });

  it('menolak tautan pesan pribadi WhatsApp, bukan grup', () => {
    expect(galatTautanGrup('https://wa.me/628123456789')).toContain('undangan grup WhatsApp');
  });

  it('menolak kode undangan yang terlalu pendek', () => {
    expect(galatTautanGrup('https://chat.whatsapp.com/abc')).toContain('undangan grup WhatsApp');
  });
});

describe('POLA_TAUTAN_GRUP', () => {
  it('sama ketatnya dengan check constraint di database', () => {
    expect(POLA_TAUTAN_GRUP.test(TAUTAN)).toBe(true);
    expect(POLA_TAUTAN_GRUP.test('https://chat.whatsapp.com/')).toBe(false);
    expect(POLA_TAUTAN_GRUP.test('https://chat.whatsapp.com/kode spasi')).toBe(false);
  });
});

describe('galatCatatanGrup', () => {
  it('menerima catatan pendek dan kosong', () => {
    expect(galatCatatanGrup('')).toBeNull();
    expect(galatCatatanGrup('Grup peserta seminar, bukan panitia.')).toBeNull();
  });

  it('menolak catatan yang melebihi batas', () => {
    expect(galatCatatanGrup('a'.repeat(201))).toContain('maksimal 200');
  });
});

describe('kodeUndangan', () => {
  it('mengambil kode dari kedua bentuk tautan', () => {
    expect(kodeUndangan(TAUTAN)).toBe('HxK9mQ2pLv4RtZ7nAs3Bd1');
    expect(kodeUndangan('https://chat.whatsapp.com/invite/HxK9mQ2pLv4RtZ7n')).toBe('HxK9mQ2pLv4RtZ7n');
  });

  it('mengembalikan string kosong untuk tautan yang tidak dikenali', () => {
    expect(kodeUndangan('https://t.me/grupkampus')).toBe('');
  });
});
