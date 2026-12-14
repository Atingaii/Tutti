import { execFile } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'

export function mailbox(value) {
  const email = typeof value === 'string' ? value.trim().toLowerCase() : ''
  if (!email || email.length > 254 || /[\r\n]/.test(value)) return null
  const [local, domain, extra] = email.split('@')
  if (
    !domain ||
    extra !== undefined ||
    local.length > 64 ||
    !/^[a-z0-9_+][a-z0-9_+.-]*$/.test(local) ||
    local.endsWith('.') ||
    local.includes('..')
  )
    return null
  const labels = domain.split('.')
  if (
    labels.length < 2 ||
    labels.some((label) => !/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))
  )
    return null
  return email
}

export async function verifyChallenge(config, token, ip, hostname, action) {
  if (typeof token !== 'string' || !token.trim() || token.length > 2048) return false
  const response = await (config.verify ?? fetch)(
    'https://challenges.cloudflare.com/turnstile/v0/siteverify',
    {
      method: 'POST',
      redirect: 'error',
      signal: AbortSignal.timeout(7000),
      body: new URLSearchParams({ secret: config.secret, response: token, remoteip: ip }),
    },
  )
  if (!response.ok) throw new Error('Verification unavailable')
  const result = await response.json()
  return result.success === true && result.hostname === hostname && result.action === action
}

// Keep the challenge script out of the application document and its CSP.
export function challengeFrame(response, sitekey, action) {
  const nonce = randomBytes(18).toString('base64')
  response.writeHead(200, {
    'Cache-Control': 'no-store',
    'Content-Type': 'text/html; charset=utf-8',
    'Referrer-Policy': 'strict-origin',
    'X-Frame-Options': 'SAMEORIGIN',
    'Content-Security-Policy': `default-src 'none'; script-src 'nonce-${nonce}' https://challenges.cloudflare.com; frame-src https://challenges.cloudflare.com; connect-src https://challenges.cloudflare.com; style-src 'unsafe-inline'; frame-ancestors 'self'; base-uri 'none'; form-action 'none'`,
  })
  response.end(`<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
  <style>:root{color-scheme:light dark}body{margin:0;display:grid;place-items:center}</style></head><body><div id="check"></div>
  <script nonce="${nonce}">
    const notify = token => parent.postMessage({type:'tutti-signup',token},location.origin)
    function ready(){
      parent.postMessage({type:'tutti-signup-ready'},location.origin)
      turnstile.render('#check',{sitekey:'${sitekey}',action:'${action}',size:innerWidth < 300?'compact':'normal',
        callback:notify,'error-callback':()=>notify(''),'expired-callback':()=>notify(''),'timeout-callback':()=>notify('')})
    }
  </script>
  <script src="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit&amp;onload=ready" async defer></script></body></html>`)
}

function copy(language) {
  return language === 'zh-CN'
    ? {
        lang: 'zh-CN',
        subject: 'Tutti 注册验证码',
        label: '验证邮箱',
        title: '欢迎使用 Tutti',
        instruction: '请在注册页面输入下方验证码。',
        expires: '5 分钟内有效，仅可使用一次。',
        safety:
          '请勿向任何人透露验证码，包括 Tutti 工作人员。如果你没有注册 Tutti，请忽略这封邮件。',
      }
    : {
        lang: 'en',
        subject: 'Your Tutti verification code',
        label: 'VERIFY YOUR EMAIL',
        title: 'Welcome to Tutti',
        instruction: 'Enter this code on the sign-up page.',
        expires: 'Use once within 5 minutes.',
        safety:
          'Never share your code, even with Tutti staff. If you didn’t sign up for Tutti, you can ignore this email.',
      }
}

export function verificationEmail({ code, language, origin, purpose, resetChallenge }) {
  if (!/^[0-9]{6}$/.test(code)) throw new Error('Invalid code')
  const m = copy(language)
  const zh = language === 'zh-CN'
  if (purpose === 'reset')
    Object.assign(
      m,
      zh
        ? {
            subject: 'Tutti 密码重置验证码',
            label: '账号安全',
            title: '重置密码',
            instruction: '请在 Tutti 找回密码页面输入下方验证码。',
            safety:
              '请勿将验证码告诉任何人。如果你没有申请重置密码，请忽略这封邮件，你的密码不会改变。',
          }
        : {
            subject: 'Reset your Tutti password',
            label: 'ACCOUNT SECURITY',
            title: 'Reset your password',
            instruction: 'Enter this code on the Tutti password reset page.',
            safety:
              'Never share this code. If you didn’t request a reset, ignore this email. Your password won’t change.',
          },
    )
  if (purpose === 'verify')
    Object.assign(
      m,
      zh
        ? {
            subject: 'Tutti 邮箱验证',
            label: '账号安全',
            title: '验证你的邮箱',
            instruction: '请在 Tutti「我的账号」中输入验证码，开通密码找回。',
            safety: '如果你没有申请验证邮箱，请忽略这封邮件。请勿向任何人透露验证码。',
          }
        : {
            subject: 'Verify your Tutti email',
            label: 'ACCOUNT SECURITY',
            title: 'Verify your email',
            instruction: 'Enter this code in My account to enable password recovery.',
            safety:
              'Never share this code. If you didn’t request email verification, ignore this message.',
          },
    )
  const mark = origin
    ? `<img src="${new URL(origin).origin}/assets/tutti-83b92370.png" alt="" width="32" height="32" style="width:32px;height:32px;border:0;vertical-align:middle">&nbsp;`
    : ''
  if (origin) {
    const site = new URL(origin).host
    m.instruction += zh ? ` 仅在 ${site} 输入此验证码。` : ` Only enter this code on ${site}.`
  }
  if (purpose === 'reset' && origin && /^[a-zA-Z0-9_-]{43}$/.test(resetChallenge ?? '')) {
    m.instruction += ' ' + new URL(origin).origin + '/forgot-password#reset=' + resetChallenge
  }
  const text = [m.title, m.instruction, code, m.expires, m.safety].join('\n\n')
  const html = `<!doctype html><html lang="${m.lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${m.subject}</title></head>
<body style="margin:0;background:#fbf8f3;color:#252320;font-family:Arial,'PingFang SC','Microsoft YaHei',sans-serif">
<div style="display:none;max-height:0;overflow:hidden">${m.instruction}</div>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td align="center" style="padding:36px 12px">
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:500px;background:#ffffff;border:1px solid #eee7df;border-radius:22px">
<tr><td style="padding:32px 30px 24px">
<table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td style="font-size:28px;font-weight:800;letter-spacing:-1px">${mark}Tutti</td>
<td align="right" style="font-size:11px;letter-spacing:1.4px;color:#a23a22;font-weight:bold">${m.label}</td></tr></table>
<h1 style="font-size:26px;letter-spacing:-.4px;margin:32px 0 10px">${m.title}</h1>
<p style="font-size:15px;color:#57534e;line-height:1.65;margin:0 0 22px">${m.instruction}</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#fff3eb;border-radius:14px"><tr><td align="center" style="padding:22px 0">
<div dir="ltr" style="font:700 32px/1.4 'Courier New',monospace;letter-spacing:6px;color:#a73519;padding-left:6px">${code}</div>
<p style="margin:6px 0 0;font-size:13px;color:#764a3a">${m.expires}</p></td></tr></table>
<p style="margin:26px 0 0;padding-top:18px;border-top:1px solid #eee7df;color:#706b64;font-size:13px;line-height:1.7">${m.safety}</p>
</td></tr></table></td></tr></table></body></html>`
  return { subject: m.subject, html, text }
}

export function submitMail(from, message) {
  const { email } = message
  if (!email || !from || email !== mailbox(email) || from !== mailbox(from))
    throw new Error('Invalid envelope')
  const { subject, text, html } = verificationEmail(message)
  const boundary = 'tutti-' + randomUUID()
  const base64 = (value) => Buffer.from(value).toString('base64')
  const part = (type, content) => [
    `--${boundary}`,
    `Content-Type: text/${type}; charset=UTF-8`,
    'Content-Transfer-Encoding: base64',
    '',
    ...base64(content).match(/.{1,76}/g),
  ]
  const mail = [
    `From: Tutti <${from}>`,
    `To: <${email}>`,
    `Subject: =?UTF-8?B?${base64(subject)}?=`,
    `Date: ${new Date().toUTCString()}`,
    `Message-ID: <${randomUUID()}@${from.split('@')[1]}>`,
    'Auto-Submitted: auto-generated',
    'MIME-Version: 1.0',
    `Content-Type: multipart/alternative; boundary="${boundary}"`,
    '',
    ...part('plain', text),
    ...part('html', html),
    `--${boundary}--`,
    '',
  ].join('\r\n')
  return new Promise((resolve, reject) => {
    const child = execFile(
      '/usr/sbin/sendmail',
      ['-i', '-f', from, '--', email],
      { timeout: 3000, maxBuffer: 4096, env: { PATH: '/usr/sbin:/usr/bin:/bin' } },
      (error) => (error ? reject(error) : resolve()),
    )
    child.stdin.on('error', reject)
    child.stdin.end(mail)
  })
}
