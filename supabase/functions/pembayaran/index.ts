// Edge Function Supabase (Deno): membuat transaksi Midtrans dan mengecek statusnya.
//
// Dipasang lewat Supabase Dashboard > Edge Functions > Deploy a new function
// dengan nama "pembayaran", biarkan "Verify JWT" menyala.
//
// Rahasia yang wajib diisi di Dashboard > Edge Functions > Secrets:
//   MIDTRANS_SERVER_KEY   server key dari dasbor Midtrans (sandbox atau produksi)
//   MIDTRANS_PRODUCTION   isi "true" hanya untuk transaksi sungguhan
// Server key Production dan Sandbox berbeda; key yang tidak serasi dengan
// MIDTRANS_PRODUCTION ditolak Midtrans dengan status 401.
// SUPABASE_URL, SUPABASE_ANON_KEY, dan SUPABASE_SERVICE_ROLE_KEY sudah
// tersedia otomatis di lingkungan Edge Function, tidak perlu diisi.
//
// Nominal tidak pernah diterima dari browser: selalu diambil dari kolom harga
// di database oleh fungsi siapkan_pembayaran.

import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';

const PRODUKSI = Deno.env.get('MIDTRANS_PRODUCTION') === 'true';
const SNAP_URL = PRODUKSI
  ? 'https://app.midtrans.com/snap/v1/transactions'
  : 'https://app.sandbox.midtrans.com/snap/v1/transactions';
const STATUS_URL = PRODUKSI ? 'https://api.midtrans.com/v2' : 'https://api.sandbox.midtrans.com/v2';
// Harus sama dengan interval di siapkan_pembayaran (migrasi 15) dan
// BATAS_BAYAR_MENIT di src/lib/pembayaran.ts.
const BATAS_BAYAR_MENIT = 15;
// Hanya metode dengan biaya persentase kecil. Virtual account dan gerai
// dikenai biaya tetap sekitar Rp4.000 per transaksi, lebih mahal dari tiket
// murah yang harganya mulai Rp1.000. QRIS tetap bisa dibayar dari e-wallet
// atau m-banking apa pun, termasuk ShopeePay, OVO, dan DANA. Teks di
// PanelBayar, BerandaPublik, CreateEvent, dan Syarat & Ketentuan menyebut
// metode yang sama.
const METODE_DIIZINKAN = ['other_qris', 'gopay'];

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function jawab(isi: unknown, status = 200): Response {
  return new Response(JSON.stringify(isi), {
    status,
    headers: { ...CORS, 'Content-Type': 'application/json' },
  });
}

function otorisasiMidtrans(serverKey: string): string {
  return 'Basic ' + btoa(`${serverKey}:`);
}

// Menebak jenis kunci yang terpasang di MIDTRANS_SERVER_KEY tanpa mencatat
// isinya, supaya penolakan 401 dari Midtrans bisa dilacak dari log: kunci
// yang tertukar dengan client key atau Signature Secret Key, atau key sandbox.
function jenisKunci(kunci: string): string {
  const signature = (Deno.env.get('MIDTRANS_SIGNATURE_KEY') ?? '').trim();
  if (signature && kunci === signature) return 'sama dengan MIDTRANS_SIGNATURE_KEY';
  if (/^(SB-)?Mid-client-/.test(kunci)) return 'client key';
  if (/^SB-Mid-server-/.test(kunci)) return 'server key sandbox (SB-)';
  if (/^Mid-server-/.test(kunci)) return 'server key (Mid-server-)';
  return 'format tidak dikenal';
}

// Nama item di Midtrans dibatasi 50 karakter. Kode vouchernya didahulukan,
// lalu judulnya dipotong sesuai sisa ruang, supaya keterangan voucher tidak
// ikut hilang pada event yang judulnya panjang.
function namaItem(judul: string, kodeVoucher?: string | null): string {
  if (!kodeVoucher) return judul.slice(0, 50);
  const akhiran = ` (voucher ${kodeVoucher})`;
  return (judul.slice(0, Math.max(0, 50 - akhiran.length)) + akhiran).slice(0, 50);
}

// Harus sama dengan statusDariMidtrans di src/lib/pembayaran.ts (yang punya test).
function statusDariMidtrans(transaksi?: string, fraud?: string): 'lunas' | 'gagal' | 'kedaluwarsa' | null {
  if (transaksi === 'settlement') return 'lunas';
  if (transaksi === 'capture') return fraud === 'challenge' ? null : 'lunas';
  if (transaksi === 'deny' || transaksi === 'cancel' || transaksi === 'failure') return 'gagal';
  if (transaksi === 'expire') return 'kedaluwarsa';
  return null;
}

async function buat(
  server: SupabaseClient,
  userId: string,
  eventId: string,
  serverKey: string,
  kodeVoucher?: string | null,
): Promise<Response> {
  // Yang dikirim hanya kodenya. Potongan dicari siapkan_pembayaran dari tabel
  // voucher, dengan alasan yang sama seperti harga: nominal yang datang dari
  // browser tidak boleh dipercaya.
  const { data, error } = await server.rpc('siapkan_pembayaran', {
    p_event_id: eventId,
    p_user_id: userId,
    p_order_id: `KH-${crypto.randomUUID()}`,
    p_kode_voucher: kodeVoucher ?? null,
  });
  if (error) return jawab({ error: error.message }, 400);

  // Transaksi sebelumnya masih berlaku: pakai token yang sama.
  if (data.snapToken) return jawab({ token: data.snapToken, orderId: data.orderId });

  const respons = await fetch(SNAP_URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Accept: 'application/json',
      Authorization: otorisasiMidtrans(serverKey),
    },
    body: JSON.stringify({
      transaction_details: { order_id: data.orderId, gross_amount: data.jumlah },
      // Satu baris berisi nominal akhir, bukan tiket penuh ditambah baris
      // potongan bernilai negatif: jumlah item_details wajib sama persis
      // dengan gross_amount, dan satu baris menutup kemungkinan selisih.
      // Kode vouchernya ikut di nama supaya terbaca di riwayat Midtrans.
      item_details: [
        {
          id: eventId.slice(0, 50),
          price: data.jumlah,
          quantity: 1,
          name: namaItem(String(data.judul), data.kodeVoucher),
        },
      ],
      customer_details: { first_name: String(data.nama).slice(0, 255), email: data.email },
      expiry: { unit: 'minutes', duration: BATAS_BAYAR_MENIT },
      enabled_payments: METODE_DIIZINKAN,
    }),
  });
  const hasil = await respons.json().catch(() => ({}));

  if (!respons.ok || !hasil.token) {
    // Petunjuk untuk log tanpa membocorkan kuncinya.
    console.warn('Midtrans menolak pembuatan transaksi', JSON.stringify({
      status: respons.status,
      produksi: PRODUKSI,
      jenis_kunci: jenisKunci(serverKey),
      panjang_kunci: serverKey.length,
      jawaban: JSON.stringify(hasil).slice(0, 300),
    }));
    // Lepas tahanan kursinya supaya tidak menggantung sampai batas bayar.
    await server.rpc('konfirmasi_pembayaran', {
      p_order_id: data.orderId,
      p_status: 'gagal',
      p_metode: null,
      p_jumlah: null,
    });
    const alasan = Array.isArray(hasil.error_messages) ? hasil.error_messages.join(', ') : `status ${respons.status}`;
    return jawab({ error: `Midtrans menolak transaksi: ${alasan}` }, 502);
  }

  await server.rpc('simpan_token_pembayaran', { p_order_id: data.orderId, p_token: hasil.token });
  return jawab({ token: hasil.token, orderId: data.orderId });
}

async function cek(server: SupabaseClient, userId: string, orderId: string, serverKey: string): Promise<Response> {
  const { data: bayar } = await server
    .from('pembayaran')
    .select('user_id, status')
    .eq('order_id', orderId)
    .maybeSingle();
  if (!bayar || bayar.user_id !== userId) return jawab({ error: 'Transaksi tidak ditemukan.' }, 404);
  if (bayar.status !== 'menunggu') return jawab({ status: bayar.status });

  // Ditanyakan langsung ke Midtrans memakai server key, jadi tidak perlu
  // memeriksa tanda tangan seperti pada notifikasi.
  const respons = await fetch(`${STATUS_URL}/${encodeURIComponent(orderId)}/status`, {
    headers: { Accept: 'application/json', Authorization: otorisasiMidtrans(serverKey) },
  });
  const hasil = await respons.json().catch(() => ({}));

  // 404 dari Midtrans berarti peserta belum memilih metode pembayaran.
  const status = statusDariMidtrans(hasil.transaction_status, hasil.fraud_status);
  if (!status) return jawab({ status: 'menunggu' });

  const { data, error } = await server.rpc('konfirmasi_pembayaran', {
    p_order_id: orderId,
    p_status: status,
    p_metode: hasil.payment_type ?? null,
    p_jumlah: Math.round(Number(hasil.gross_amount)),
  });
  if (error) return jawab({ error: error.message }, 400);
  return jawab({ status: data });
}

interface StatusMidtrans {
  ditemukan: boolean;
  status: 'lunas' | 'gagal' | 'kedaluwarsa' | null;
  metode: string | null;
  jumlah: number;
}

async function tanyaStatus(orderId: string, serverKey: string): Promise<StatusMidtrans> {
  const respons = await fetch(`${STATUS_URL}/${encodeURIComponent(orderId)}/status`, {
    headers: { Accept: 'application/json', Authorization: otorisasiMidtrans(serverKey) },
  });
  const hasil = await respons.json().catch(() => ({}));
  // Midtrans menjawab 404 (di status HTTP atau di isi) kalau peserta belum memilih metode.
  const ditemukan = respons.status !== 404 && hasil.status_code !== '404';
  return {
    ditemukan,
    status: ditemukan ? statusDariMidtrans(hasil.transaction_status, hasil.fraud_status) : null,
    metode: hasil.payment_type ?? null,
    jumlah: Math.round(Number(hasil.gross_amount)),
  };
}

// Midtrans mengunci order pada metode pertama yang dipilih peserta. Untuk
// berganti metode, order lama diakhiri di Midtrans (supaya tagihan lamanya
// tidak bisa dibayar lagi), dilepas di database, lalu dibuat order baru.
async function ganti(server: SupabaseClient, userId: string, orderId: string, serverKey: string): Promise<Response> {
  const { data: bayar } = await server
    .from('pembayaran')
    .select('user_id, event_id, status, snap_token, kode_voucher')
    .eq('order_id', orderId)
    .maybeSingle();
  if (!bayar || bayar.user_id !== userId) return jawab({ error: 'Transaksi tidak ditemukan.' }, 404);
  if (bayar.status !== 'menunggu') return jawab({ status: bayar.status });

  let info = await tanyaStatus(orderId, serverKey);

  // Belum ada metode yang dipilih: jendela yang sama masih menampilkan semua metode.
  if (!info.ditemukan && bayar.snap_token) return jawab({ token: bayar.snap_token, orderId });

  if (info.ditemukan && info.status === null) {
    // Masih menunggu dibayar: akhiri di Midtrans, lalu pastikan hasilnya.
    await fetch(`${STATUS_URL}/${encodeURIComponent(orderId)}/expire`, {
      method: 'POST',
      headers: { Accept: 'application/json', Authorization: otorisasiMidtrans(serverKey) },
    });
    info = await tanyaStatus(orderId, serverKey);
    if (info.status === null) {
      return jawab({ error: 'Metode pembayaran belum bisa diganti. Tunggu sebentar, lalu coba lagi.' }, 409);
    }
  }

  // Peserta ternyata sudah membayar order lama: catat lunas, jangan buat tagihan kedua.
  if (info.status === 'lunas') {
    const { data, error } = await server.rpc('konfirmasi_pembayaran', {
      p_order_id: orderId,
      p_status: 'lunas',
      p_metode: info.metode,
      p_jumlah: info.jumlah,
    });
    if (error) return jawab({ error: error.message }, 400);
    return jawab({ status: data });
  }

  const { error } = await server.rpc('konfirmasi_pembayaran', {
    p_order_id: orderId,
    p_status: info.status ?? 'gagal',
    p_metode: info.metode,
    p_jumlah: null,
  });
  if (error) return jawab({ error: error.message }, 400);

  // Vouchernya ikut ke order baru, kalau tidak peserta kehilangan potongannya
  // hanya karena berganti metode pembayaran.
  return buat(server, userId, bayar.event_id, serverKey, bayar.kode_voucher);
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return jawab({ error: 'Metode tidak didukung.' }, 405);

  // Spasi atau baris baru yang ikut tersalin saat mengisi secret membuat
  // Midtrans menolak kuncinya (401), jadi dibuang lebih dulu.
  const serverKey = (Deno.env.get('MIDTRANS_SERVER_KEY') ?? '').trim();
  if (!serverKey) {
    return jawab({ error: 'MIDTRANS_SERVER_KEY belum diisi di Supabase > Edge Functions > Secrets.' }, 500);
  }

  const url = Deno.env.get('SUPABASE_URL')!;
  const pengguna = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, {
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  });
  const { data: { user } } = await pengguna.auth.getUser();
  if (!user) return jawab({ error: 'Harus masuk terlebih dahulu.' }, 401);

  let isi: { aksi?: string; eventId?: string; orderId?: string; kodeVoucher?: string };
  try {
    isi = await req.json();
  } catch {
    return jawab({ error: 'Permintaan tidak valid.' }, 400);
  }

  const server = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  if (isi.aksi === 'buat' && isi.eventId) {
    return buat(server, user.id, isi.eventId, serverKey, isi.kodeVoucher ?? null);
  }
  if (isi.aksi === 'cek' && isi.orderId) return cek(server, user.id, isi.orderId, serverKey);
  if (isi.aksi === 'ganti' && isi.orderId) return ganti(server, user.id, isi.orderId, serverKey);
  return jawab({ error: 'Aksi tidak dikenal.' }, 400);
});
