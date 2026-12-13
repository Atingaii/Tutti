const el = (id) => document.getElementById(id)
const zh = chrome.i18n.getUILanguage().startsWith('zh')
const t = (en, cn) => (zh ? cn : en)
document.documentElement.lang = zh ? 'zh-CN' : 'en'
el('connect').textContent = t('Reconnect', '重新连接')
el('focusKettu').textContent = t('Open Tutti', '打开 Tutti')
el('detachTab').textContent = t('Disconnect debugger', '断开调试')
el('renameProfile').textContent = t('Save', '保存')
document.querySelector('label').textContent = t('Profile', '配置名称')
let tabId,
  share,
  control,
  serial = 0
async function render(action) {
  const current = ++serial
  const response = await chrome.runtime.sendMessage({
    action,
    tabId,
    profileName: el('profile').value,
  })
  if (current !== serial) return
  const { state, valid, attached, profileName, owned } = response
  tabId = response.tabId
  el('status').textContent = state ? t('Connected', '已连接') : t('Disconnected', '未连接')
  el('connect').hidden = !!state
  document.querySelector('section').hidden = !state
  if (!state) {
    const hints = {
      connecting: t('Connecting to Tutti…', '正在连接 Tutti…'),
      host: t(
        'Register the native host in Tutti → Settings → Browser.',
        '请到 Tutti 设置 → 浏览器，重新注册本机宿主。',
      ),
      version: t(
        'Update both Tutti and this extension from the same release.',
        '连接协议不兼容，请从同一版本更新 Tutti 和扩展。',
      ),
    }
    el('detail').textContent =
      hints[response.problem] ||
      t('Open the Tutti desktop app, then reconnect.', '请启动 Tutti 桌面端后重新连接。')
    return
  }
  if (!el('profile').value) el('profile').value = profileName || 'Default'
  const shared = state.sharedTabIds.includes(tabId) || state.permittedTabIds?.includes(tabId)
  if (valid && !owned && !shared && !state.ownedTabIds.includes(tabId))
    el('status').textContent = t('Connected · tab not shared', '已连接 · 当前标签页未共享')
  const active = state.controlKind === 'agent'
  share = shared ? 'revokeTab' : 'shareTab'
  control = active ? 'takeOver' : 'handBack'
  el('detail').textContent = !valid
    ? t('Open a regular website to share it.', '请打开普通网页再共享。')
    : state.actionFeedback?.kind === 'error'
      ? state.actionFeedback.message
      : state.controlReason ||
        state.sessionTitle ||
        (state.pendingShare
          ? t('Waiting for a chat', '等待绑定会话')
          : t(
              'Share a tab with a regular Tutti chat. The agent can read and interact with the page.',
              '共享后，Tutti 普通会话中的智能体可以读取和操作此标签页。',
            ))
  el('shareTab').textContent = shared
    ? t('Stop sharing this tab', '停止共享当前标签页')
    : t('Share this tab', '共享当前标签页')
  el('shareTab').hidden = owned || state.ownedTabIds.includes(tabId)
  el('shareTab').disabled = !valid
  el('takeOver').hidden = !valid || state.controlKind === 'idle' || state.activeTabId !== tabId
  el('takeOver').textContent = active
    ? t('Take control', '我来接管')
    : t('Return to agent', '交还智能体')
  el('detachTab').hidden = !attached
}
for (const button of document.querySelectorAll('button:not(form button)')) {
  button.onclick = () =>
    render(button.id === 'shareTab' ? share : button.id === 'takeOver' ? control : button.id)
}
document.querySelector('form').onsubmit = (e) => {
  e.preventDefault()
  void render('renameProfile')
}
chrome.runtime.onMessage.addListener((m) => {
  if (m.type === 'refresh') void render()
})
void render('connect')
