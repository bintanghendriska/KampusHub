/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { useState } from 'react';
import { Link } from 'react-router-dom';
import { QRCodeSVG } from 'qrcode.react';
import { Banknote, Clock, ShieldCheck, Ticket, UserCheck } from 'lucide-react';
import { Modal } from './ui/Modal';
import { Button } from './ui/Button';
import { Event, Pembayaran } from '../types';
import { formatRupiah } from '../lib/pembayaran';
import { BATAS_BAYAR_TUNAI_JAM, formatKodeBayar, labelBatasTunai } from '../lib/bayar-tunai';

/**
 * Konfirmasi sebelum kode bayar tunai dibuat. Membuat kode langsung menahan
 * satu kursi, jadi peserta diminta setuju dulu seperti pada pembayaran QRIS.
 */
export function KonfirmasiTunai({
  event,
  memproses,
  pesan,
  onBatal,
  onLanjut,
}: {
  event: Pick<Event, 'title' | 'organizerName' | 'harga'>;
  memproses: boolean;
  pesan: string;
  onBatal: () => void;
  onLanjut: () => void;
}) {
  const [setuju, setSetuju] = useState(false);
  const harga = formatRupiah(event.harga ?? 0);

  return (
    <Modal onClose={memproses ? () => {} : onBatal} label="Bayar tunai ke panitia" className="max-w-md">
      <div className="space-y-5">
        <div className="pr-8">
          <p className="eyebrow mb-1">Bayar tunai ke panitia</p>
          <h3 className="editorial-title text-2xl leading-tight text-ink">{event.title}</h3>
          <p className="mt-1 text-sm text-ink/70">Diselenggarakan oleh {event.organizerName}</p>
        </div>

        <div className="flex items-center justify-between gap-3 rounded-lg border-2 border-ink bg-paper p-4">
          <span className="flex items-center gap-2 text-sm text-ink">
            <Ticket size={16} aria-hidden="true" /> Tiket · 1 orang
          </span>
          <span className="font-editorial text-xl font-extrabold tabular-nums text-ink">{harga}</span>
        </div>

        <ol className="space-y-2 text-sm text-ink/80">
          <li className="flex gap-2">
            <Banknote size={16} className="mt-0.5 shrink-0" aria-hidden="true" />
            <span>Anda mendapat kode bayar. Tunjukkan kode itu ke panitia dan serahkan uang {harga}.</span>
          </li>
          <li className="flex gap-2">
            <Clock size={16} className="mt-0.5 shrink-0" aria-hidden="true" />
            <span>
              Kursi Anda ditahan paling lama <strong>{BATAS_BAYAR_TUNAI_JAM} jam</strong>. Lewat dari itu, kodenya
              batal dan kursi dilepas.
            </span>
          </li>
          <li className="flex gap-2">
            <UserCheck size={16} className="mt-0.5 shrink-0" aria-hidden="true" />
            <span>E-tiket terbit begitu panitia menerima uangnya, dan Anda mendapat notifikasi sebagai bukti.</span>
          </li>
          <li className="flex gap-2">
            <ShieldCheck size={16} className="mt-0.5 shrink-0" aria-hidden="true" />
            <span>Pendaftaran tidak bisa dibatalkan setelah lunas.</span>
          </li>
        </ol>

        <label className="flex cursor-pointer items-start gap-3 rounded-lg border-2 border-ink bg-stabilo/30 p-3 text-sm text-ink">
          <input
            type="checkbox"
            checked={setuju}
            onChange={e => setSetuju(e.target.checked)}
            className="mt-0.5 h-5 w-5 shrink-0 accent-pulpen"
          />
          <span>
            Saya akan membayar langsung ke panitia dan menyetujui{' '}
            <Link to="/syarat-ketentuan" target="_blank" className="font-bold underline">Syarat &amp; Ketentuan</Link>.
          </span>
        </label>

        {pesan && <p className="mading-alert" role="alert">{pesan}</p>}

        <div className="flex gap-3">
          <Button variant="outline" className="flex-1" onClick={onBatal} disabled={memproses}>
            Kembali
          </Button>
          <Button className="flex-[2]" onClick={onLanjut} loading={memproses} disabled={!setuju}>
            Buat Kode Bayar
          </Button>
        </div>
      </div>
    </Modal>
  );
}

/**
 * Kode bayar tunai yang sedang berlaku. Peserta menunjukkan QR atau kodenya
 * ke panitia; halaman ini memeriksa sendiri tiap beberapa detik apakah uangnya
 * sudah diterima.
 */
export function KartuKodeBayar({
  pembayaran,
  memproses,
  onBatalkan,
}: {
  pembayaran: Pick<Pembayaran, 'kodeBayar' | 'jumlah' | 'batasBayar'>;
  memproses: boolean;
  onBatalkan: () => void;
}) {
  const [yakinBatal, setYakinBatal] = useState(false);
  const kode = pembayaran.kodeBayar ? formatKodeBayar(pembayaran.kodeBayar) : '';

  return (
    <div className="space-y-4 rounded-lg border-2 border-ink bg-stabilo/20 p-4" role="status">
      <div>
        <p className="eyebrow">Bayar tunai ke panitia</p>
        <p className="font-editorial text-2xl font-extrabold tabular-nums text-ink">{formatRupiah(pembayaran.jumlah)}</p>
        <p className="text-sm text-ink/70">
          Kursi ditahan sampai {labelBatasTunai(pembayaran.batasBayar)} WIB.
        </p>
      </div>

      {kode && (
        <div className="flex flex-col items-center gap-2 rounded-lg border-2 border-ink bg-white p-4">
          <QRCodeSVG value={kode} size={168} bgColor="#ffffff" fgColor="#121212" level="Q" includeMargin={false} />
          <p className="font-mono text-2xl font-bold tracking-widest text-ink">{kode}</p>
          <p className="text-center text-xs text-ink/60">Tunjukkan kode ini ke panitia saat membayar.</p>
        </div>
      )}

      <p className="text-sm text-ink/80">
        E-tiket muncul di halaman ini dan di menu Tiket begitu panitia menerima uangnya. Jangan bayar ke orang yang
        tidak bisa memindai kode ini.
      </p>

      {yakinBatal ? (
        <div className="space-y-2">
          <p className="text-sm font-semibold text-ink">
            Batalkan kode ini? Kursi Anda dilepas, dan Anda bisa memilih QRIS atau GoPay setelahnya.
          </p>
          <div className="flex gap-2">
            <Button variant="ghost" className="flex-1" onClick={() => setYakinBatal(false)} disabled={memproses}>
              Tidak jadi
            </Button>
            <Button variant="danger" className="flex-1" onClick={onBatalkan} loading={memproses}>
              Ya, batalkan
            </Button>
          </div>
        </div>
      ) : (
        <Button variant="outline" className="w-full" onClick={() => setYakinBatal(true)} disabled={memproses}>
          Batalkan Kode Bayar
        </Button>
      )}
    </div>
  );
}
