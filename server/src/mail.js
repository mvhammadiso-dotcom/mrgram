'use strict';
/**
 * Email yuborish (tasdiqlash kodlari uchun).
 *
 * Render'ning bepul tarifida SMTP portlari yopiq, shuning uchun xatlar HTTP API
 * orqali yuboriladi. Quyidagilardan bittasini env'ga qo'shing:
 *   BREVO_API_KEY  — brevo.com (kuniga 300 ta xat bepul, domen shart emas)
 *   RESEND_API_KEY — resend.com (o'z domeningiz bo'lsa)
 * va MAIL_FROM — jo'natuvchi manzil (Brevo'da tasdiqlangan "sender" email).
 * Ixtiyoriy: MAIL_FROM_NAME (standart: mrgram).
 *
 * Hech biri sozlanmagan bo'lsa, ro'yxatdan o'tish kodsiz ishlayveradi
 * (server ishga tushganda ogohlantirish yoziladi).
 */

let override = null; // testlar uchun: setTransport(fn)

function provider(env = process.env) {
  if (!env.MAIL_FROM) return null;
  if (env.BREVO_API_KEY) return 'brevo';
  if (env.RESEND_API_KEY) return 'resend';
  return null;
}

function mailEnabled() {
  return Boolean(override) || provider() !== null;
}

async function sendMail({ to, subject, text, html }) {
  if (override) return override({ to, subject, text, html });
  const env = process.env;
  const p = provider(env);
  if (!p) throw new Error('mail_not_configured');
  const fromName = env.MAIL_FROM_NAME || 'mrgram';
  let res;
  if (p === 'brevo') {
    res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: { 'api-key': env.BREVO_API_KEY, 'content-type': 'application/json', accept: 'application/json' },
      body: JSON.stringify({
        sender: { email: env.MAIL_FROM, name: fromName },
        to: [{ email: to }],
        subject,
        textContent: text,
        htmlContent: html,
      }),
    });
  } else {
    res = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { authorization: `Bearer ${env.RESEND_API_KEY}`, 'content-type': 'application/json' },
      body: JSON.stringify({ from: `${fromName} <${env.MAIL_FROM}>`, to: [to], subject, text, html }),
    });
  }
  if (!res.ok) {
    const body = await res.text().catch(() => '');
    throw new Error(`mail_failed ${res.status} ${body.slice(0, 200)}`);
  }
}

const TEXTS = {
  signup: {
    uz: ['mrgram tasdiqlash kodi', "Ro'yxatdan o'tish uchun kod"],
    ru: ['Код подтверждения mrgram', 'Код для регистрации'],
    en: ['Your mrgram code', 'Your sign-up code'],
  },
  reset: {
    uz: ['mrgram: parolni tiklash', 'Parolni tiklash kodi'],
    ru: ['mrgram: сброс пароля', 'Код для сброса пароля'],
    en: ['mrgram: reset password', 'Your password reset code'],
  },
};
const FOOT = {
  uz: "Kod 10 daqiqa amal qiladi. Agar bu siz bo'lmasangiz, xatni e'tiborsiz qoldiring.",
  ru: 'Код действует 10 минут. Если это были не вы, просто проигнорируйте письмо.',
  en: "The code is valid for 10 minutes. If this wasn't you, ignore this email.",
};

function codeMail(purpose, lang, code) {
  const l = ['uz', 'ru', 'en'].includes(lang) ? lang : 'uz';
  const [subject, title] = TEXTS[purpose][l];
  const text = `${title}: ${code}\n\n${FOOT[l]}`;
  const html = `<div style="font-family:-apple-system,Segoe UI,Roboto,sans-serif;max-width:420px;margin:auto;padding:24px;color:#111">
<div style="font-size:22px;font-weight:800;letter-spacing:-.5px">mrgram</div>
<p style="font-size:15px;margin:18px 0 8px">${title}:</p>
<div style="font-size:34px;font-weight:800;letter-spacing:8px;padding:14px 0">${code}</div>
<p style="font-size:13px;color:#666">${FOOT[l]}</p></div>`;
  return { subject: `${code} — ${subject}`, text, html };
}

module.exports = {
  mailEnabled,
  sendMail,
  codeMail,
  provider,
  setTransport: (fn) => { override = fn; },
};
