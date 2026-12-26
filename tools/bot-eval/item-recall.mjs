import assert from 'node:assert/strict'
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import { registerHooks } from 'node:module'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

// Run with node --experimental-transform-types tools/bot-eval/item-recall.mjs.
// Node needs the aliases and extension resolution normally supplied by Vite.
const source = new URL('../../src/', import.meta.url)
const hooks = registerHooks({
  resolve(specifier, context, next) {
    if (specifier.startsWith('@shared/'))
      return next(new URL(specifier.slice(1) + '.ts', source).href, context)
    if (
      specifier.startsWith('.') &&
      context.parentURL?.endsWith('.ts') &&
      !specifier.endsWith('.json')
    )
      return next(specifier + '.ts', context)
    return next(specifier, context)
  },
})
const { BotItems } = await import(new URL('agent-host/bots/items.ts', source))
hooks.deregister()

// The first text establishes the topic. The second is a relevant nonliteral follow-up.
// The third is unrelated work. A newline separates a title from a manual note.
const examples = [
  [
    'en',
    'lighthouse',
    'Lighthouse coastal beacon alignment',
    'Harbor beacon alignment schedule',
    'School beacon fundraiser',
  ],
  [
    'en',
    'bicycle',
    'Bicycle chain tension inspection',
    'Chain tension for commuter bikes',
    'Supply chain delays',
  ],
  [
    'en',
    'zeppelin',
    'Zeppelin helium envelope pressure',
    'Airship envelope helium check',
    'Stationery envelope delivery',
  ],
  [
    'en',
    'vineyard',
    'Vineyard harvest grape records',
    'Autumn grape harvest',
    'Rainwater harvest permit',
  ],
  [
    'en',
    'passport',
    'Passport embassy visa appointment',
    'Embassy visa forms',
    'Dentist appointment shift',
  ],
  ['en', 'espresso', 'Espresso grind burr calibration', 'Adjust burr grind', 'Burr oak planting'],
  [
    'en',
    'telescope',
    'Telescope lunar crater survey',
    'Lunar crater panorama stitching',
    'Customer survey results',
  ],
  [
    'en',
    'snowboard',
    'Snowboard binding stance adjustment',
    'Powder stance binding setup',
    'Binding library upgrade',
  ],
  [
    'en',
    'marathon',
    'Marathon relay baton logistics',
    'Baton relay handoff practice',
    'Network relay maintenance',
  ],
  [
    'en',
    'honeybee',
    'Honeybee hive swarm care',
    'Swarm watch for hive keepers',
    'Worker swarm scheduler',
  ],
  ['zh', '火车', '火车站台换乘路线', '铁路站台换乘指引', '电台主持排班'],
  ['zh', '咖啡', '咖啡豆烘焙温度', '手冲烘焙温度记录', '体温监测报告'],
  ['zh', '滑雪', '滑雪护具租赁价格', '雪场护具租赁清单', '汽车租赁合同'],
  ['zh', '绿茶', '绿茶春季采摘日期', '龙井春季采摘安排', '春季开学准备'],
  ['zh', '航班', '航班行李托运限制', '机场行李托运流程', '行李箱质量调查'],
  ['zh', '湿地', '湿地候鸟迁徙路线', '秋季候鸟迁徙观察', '城市发展路线'],
  ['zh', '投影', '投影镜头焦距调节', '幕布镜头焦距校准', '手机镜头维修'],
  ['zh', '钢琴', '钢琴踏板维修预约', '乐器踏板维修报价', '地铁维修公告'],
  ['zh', '月饼', '月饼莲蓉馅料采购', '中秋馅料莲蓉配方', '采购办公椅'],
  ['zh', '梅雨', '梅雨仓库防潮方案', '仓库防潮材料订单', '仓库出租合同'],
  ['mixed', 'orca', 'Orca 海洋 声学 记录', '鲸鱼海洋声学调查', '海洋垃圾清理'],
  ['mixed', '瓷器', '瓷器 kiln glaze firing', 'Pottery kiln glaze notes', 'Glass firing workshop'],
  ['mixed', 'silk', 'Silk 蚕茧纺织车间', '蚕茧纺织产量', '车间工具购买'],
  [
    'mixed',
    '岩石',
    '岩石 basalt mineral sample',
    'Volcanic basalt mineral analysis',
    'Perfume sample catalogue',
  ],
  [
    'manual',
    'satellite',
    'Satellite\norbital debris tracking',
    'Orbit safety\nmap orbital debris',
    'Dog tracking collar',
  ],
  ['manual', '小麦', '小麦\n农田灌溉预算', '旱季农田灌溉计划', '农田产权纠纷'],
  [
    'hard',
    'serverless',
    'Serverless deployment jobs lambda runtime',
    'Lambda runtime functions',
    'Nightly payroll deployment jobs report',
  ],
  [
    'hard',
    'potter',
    'Potter ceramic wheel alignment workshop',
    'Ceramic wheel repair',
    'Truck wheel alignment cost',
  ],
  [
    'hard',
    'cider',
    'Cider apple press orchard booking',
    'Orchard apple pressing',
    'Apple press conference invitation',
  ],
  [
    'hard',
    'botany',
    'Botany alpine flower census field trip',
    'Alpine flower habitat',
    'Field trip museum permission slips',
  ],
  ['shingles', '潜水', '潜水氧气瓶水下安全', '水下安全训练', '医院氧气瓶运输'],
  ['shingles', '缝纫', '缝纫工作室布料裁剪', '服装布料裁剪技巧', '摄影工作室灯光'],
  ['shingles', '快递', '快递收件人包裹签收', '包裹签收凭证', '邮件收件人名单'],
  ['shingles', '剪辑', '剪辑显示器视频调色', '视频调色教程', '办公室显示器支架'],
  [
    'template',
    'ferry',
    'Ferry harbor crossing\nAwaiting final approval from owner',
    'Harbor crossing timetable',
    'Bakery oven\nAwaiting final approval from owner',
  ],
  [
    'template',
    '种植',
    '种植果树修剪\n等待负责人确认进度',
    '果树修剪工具',
    '市区停车收费\n等待负责人确认进度',
  ],
  [
    'template',
    'oyster',
    'Oyster coastal shellfish nursery\nPlease check owner feedback',
    'Shellfish nursery expansion',
    'Ballet ticket\nPlease check owner feedback',
  ],
  [
    'template',
    '抄表',
    '抄表电费账单\n本周完成材料审核',
    '电费账单核对',
    '绘画教室\n本周完成材料审核',
  ],
  [
    'pooled',
    'atlas',
    'Atlas canyon contour mapping',
    'Contour mapping for canyon hikers',
    'Canyon pastry brand',
  ],
  ['pooled', '竹林', '竹林熊猫栖息环境', '熊猫栖息保护区', '熊猫积木玩具'],
  [
    'long',
    'trumpet',
    'Trumpet brass rehearsal seats',
    'Brass ensemble\nRehearsal arrangements for the autumn orchestra festival after several auditions near campus',
    'Leather seats sale',
  ],
  [
    'long',
    '骑行',
    '骑行公路爬坡训练',
    '山地公路爬坡\n出行前检查轮胎和车灯并携带足够饮用水防止中暑',
    '城市公路规划',
  ],
]
const secondExamples = new Map([
  ['atlas', 'Atlas pastry recipe collection'],
  ['竹林', '竹林积木模型展览'],
])
const unseen = [
  ['taxi', 'Hailing a cab'],
  ['physician', 'Doctor rounds'],
  ['律师', '法律顾问委托'],
  ['酒店', '旅馆住宿登记'],
]
const controls = [
  'saxophone',
  'tortoise',
  'antimony',
  'kangaroo',
  '算盘',
  '鲸油',
  '银杏',
  '蜻蜓',
  'ceramic capacitor',
  'canyon geology',
  '工作室出租',
  '显示器回收',
]
const items = []
const queries = []
const ctx = {
  botId: 'bot-synthetic',
  sessionId: 'private',
  sessionIds: ['private'],
  requests: [],
  owner: true,
  user: true,
}
function add(row) {
  const [title, note] = row.split('\n')
  const id = 'synthetic-' + (items.length + 1)
  const time = 1000 + ((items.length * 61) % 997)
  items.push({
    id,
    title,
    revision: 1,
    createdAt: time,
    updatedAt: time,
    archived: false,
    sessionIds: ['private'],
    requestIds: [],
    manual: note ? { latest: note } : {},
    decisions: [],
    events: [],
    readRevision: 0,
    ignored: [],
    drafts: [],
    detached: [],
  })
  return id
}
for (const [group, query, source, target, negative] of examples) {
  const direct = [add(source)]
  if (secondExamples.has(query)) direct.push(add(secondExamples.get(query)))
  const wanted = add(target)
  add(negative)
  queries.push({ query, group, direct, wanted })
}
for (const row of [
  'Book signing\nPlease check owner feedback',
  'Hockey rink\nPlease check owner feedback',
  '钓鱼证件\n本周完成材料审核',
  '新生入学\n本周完成材料审核',
])
  add(row)
for (const [query, target] of unseen)
  queries.push({ query, group: 'unseen', direct: [], wanted: add(target) })
for (const query of controls) queries.push({ query, group: 'control', direct: [] })
const fixture = { version: 1, botId: ctx.botId, items }

const folder = await mkdtemp(join(tmpdir(), 'tutti-item-recall-'))
const results = []
try {
  await mkdir(join(folder, 'items'))
  await writeFile(join(folder, 'items', 'items.json'), JSON.stringify(fixture))
  const store = new BotItems(folder)
  for (const { query, group, direct, wanted } of queries) {
    const search = async (semanticSearch) => {
      const result = await store.apply(
        { kind: 'search', query },
        { ...ctx, semanticSearch, localSearch: store.localSearch },
      )
      assert.equal(result.semantic, semanticSearch ? 'local' : 'off')
      assert.equal(result.nextOffset, undefined)
      return result.items.map((item) => item.id)
    }
    const exact = await search(false)
    const local = await search(true)
    assert.deepEqual(local.slice(0, exact.length), exact, query)
    assert(direct.every((id) => exact.includes(id)) && !exact.includes(wanted), query)
    const expected = wanted ? [...direct, wanted] : direct
    const hits = local.slice(0, 3)
    const unrelated = hits.filter((id) => !expected.includes(id))
    results.push({
      group,
      query,
      labels: expected.length,
      relevant: hits.length - unrelated.length,
      target: wanted ? hits.includes(wanted) : undefined,
      falsePositives: unrelated.length,
      addedFalsePositives: unrelated.filter((id) => !exact.includes(id)).length,
      titles: hits.map((id) => items.find((item) => item.id === id).title),
    })
  }
} finally {
  await rm(folder, { recursive: true, force: true })
}
const total = (field) => results.reduce((sum, row) => sum + row[field], 0)
console.log(
  JSON.stringify(
    {
      items: items.length,
      queries: results.length,
      k: 3,
      relevant: total('relevant'),
      labels: total('labels'),
      recalled: results.filter((row) => row.target).length,
      nonliteralTargets: results.filter((row) => row.target !== undefined).length,
      falsePositives: total('falsePositives'),
      addedFalsePositives: total('addedFalsePositives'),
      results,
    },
    null,
    2,
  ),
)
