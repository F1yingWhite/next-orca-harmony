import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
import {
  computeListItemStartPadding,
  computeListOrderedMarkerWidth,
  computeTableLayoutMetrics,
  markdownNeedsFullBubbleWidth,
  parseInlineMarkdown,
  parseMarkdownBlocks,
  splitTableRow
} from '../entry/src/main/ets/features/markdown/markdown-parser.ts'

// 1. Inline <br> handling: converts <br>, <br/>, <br /> to newlines while preserving inline code `<br>`
const plainBr = parseInlineMarkdown('第一行<br>第二行 <br/> 第三行<BR />第四行')
assert.deepEqual(plainBr, [{ kind: 'text', text: '第一行\n第二行\n第三行\n第四行', url: '' }])

const codeBr = parseInlineMarkdown('标签 `<br>` 后换行<br>下一行')
assert.deepEqual(codeBr, [
  { kind: 'text', text: '标签 ', url: '' },
  { kind: 'code', text: '<br>', url: '' },
  { kind: 'text', text: ' 后换行\n下一行', url: '' }
])

const boldBr = parseInlineMarkdown('**加粗一 <br> 加粗二**')
assert.deepEqual(boldBr, [{ kind: 'bold', text: '加粗一\n加粗二', url: '' }])

const boldStrike = parseInlineMarkdown('**~~已删除~~**')
assert.deepEqual(boldStrike, [{ kind: 'strike', text: '已删除', url: '', bold: true }])

// 2. Table row splitting: respects escaped \| and pipes inside inline code spans
assert.deepEqual(splitTableRow('| Type | `string \\| number` | Note |'), [
  'Type',
  '`string | number`',
  'Note'
])
assert.deepEqual(splitTableRow('| Type | `string | number` | a \\| b |'), [
  'Type',
  '`string | number`',
  'a | b'
])
assert.deepEqual(splitTableRow('| A | | C |'), ['A', '', 'C'])
assert.deepEqual(splitTableRow('| A | B\\|'), ['A', 'B|'])

// 3. Table blocks: parses GFM alignments, keeps columns consistent, and computes uniform column widths
const tableMd = [
  '| # | 模块 | 说明 |',
  '| :---: | :--- | ---: |',
  '| 1 | `a \\| b` | 第一行<br>第二行 |',
  '| 2 | 超长模块名称示例 | 短 |'
].join('\n')
const tableBlocks = parseMarkdownBlocks(tableMd)
assert.equal(tableBlocks.length, 1)
assert.equal(tableBlocks[0].kind, 'table')
assert.deepEqual(tableBlocks[0].table.headers, ['#', '模块', '说明'])
assert.deepEqual(tableBlocks[0].table.alignments, ['center', 'left', 'right'])
assert.deepEqual(tableBlocks[0].table.rows, [
  ['1', '`a | b`', '第一行<br>第二行'],
  ['2', '超长模块名称示例', '短']
])

const metrics = computeTableLayoutMetrics(tableBlocks[0].table, 15)
assert.equal(metrics.colWidths.length, 3)
assert.equal(
  metrics.totalWidth,
  metrics.colWidths.reduce((sum, w) => sum + w, 0)
)
// Column 0 ('#' / '1' / '2') must be narrower than Column 1 ('超长模块名称示例')
assert.ok(metrics.colWidths[0] < metrics.colWidths[1])
// Cell with <br> should size by longest individual line, not concatenated single-line width
const singleLineMetrics = computeTableLayoutMetrics(
  { headers: ['说明'], alignments: ['left'], rows: [['第一行第二行']] },
  15
)
const brLineMetrics = computeTableLayoutMetrics(
  { headers: ['说明'], alignments: ['left'], rows: [['第一行<br>第二行']] },
  15
)
assert.ok(brLineMetrics.colWidths[0] < singleLineMetrics.colWidths[0])

// Table signature changes when a new row streams in (fixes stale ArkUI ForEach key)
const tableBlocksUpdated = parseMarkdownBlocks(`${tableMd}\n| 3 | 新增 | 行 |`)
assert.notEqual(tableBlocks[0].signature, tableBlocksUpdated[0].signature)

// 4. Nested & ordered lists preserve numbering, indent, continuation lines, and aligned marker widths
const listMd = [
  '1. 第一步',
  '   - 子项 A',
  '   - [x] 已完成子项',
  '2. 第二步',
  '   续行说明',
  '10. 第十步'
].join('\n')
const listBlocks = parseMarkdownBlocks(listMd)
assert.equal(listBlocks.length, 1)
assert.equal(listBlocks[0].kind, 'list')
assert.deepEqual(
  listBlocks[0].listItems.map((it) => [it.indent, it.marker, it.taskState, it.text]),
  [
    [0, '1.', '', '第一步'],
    [1, '◦', '', '子项 A'],
    [1, '', 'done', '已完成子项'],
    [0, '2.', '', '第二步\n续行说明'],
    [0, '10.', '', '第十步']
  ]
)
assert.ok(
  computeListOrderedMarkerWidth(listBlocks[0].listItems, 15) >
    computeListOrderedMarkerWidth([listBlocks[0].listItems[0]], 15)
)

// 4b. Loose ordered list keeps one unified list block & aligns 3-space and 4-space nested children identically
const looseListBlocks = parseMarkdownBlocks(
  [
    '1. 第一项',
    '',
    '   续段说明',
    '',
    '   - 嵌套子项 A',
    '',
    '10. 第十项',
    '    - 嵌套子项 B'
  ].join('\n')
)
assert.equal(looseListBlocks.length, 1, 'loose list with blank lines stays a single list block')
assert.equal(looseListBlocks[0].kind, 'list')
assert.equal(looseListBlocks[0].listItems.length, 4)
assert.equal(looseListBlocks[0].listItems[0].text, '第一项\n\n续段说明')
assert.equal(looseListBlocks[0].listItems[1].indent, 1)
assert.equal(looseListBlocks[0].listItems[1].marker, '◦')
assert.equal(
  looseListBlocks[0].listItems[3].indent,
  1,
  '4-space child under 10. is level 1, not level 2'
)
assert.equal(looseListBlocks[0].listItems[3].marker, '◦')
const looseMarkerWidth = computeListOrderedMarkerWidth(looseListBlocks[0].listItems, 15)
assert.equal(
  computeListItemStartPadding(looseListBlocks[0].listItems, 1, 15, looseMarkerWidth),
  2 + looseMarkerWidth + 8,
  'nested bullet under 1. aligns with parent item text start'
)
assert.equal(
  computeListItemStartPadding(looseListBlocks[0].listItems, 3, 15, looseMarkerWidth),
  2 + looseMarkerWidth + 8,
  'nested bullet under 10. aligns identically with nested bullet under 1.'
)

// 5. Fenced code blocks keep <br> literal
const codeBlocks = parseMarkdownBlocks('```html\n<div>a<br>b</div>\n```')
assert.equal(codeBlocks.length, 1)
assert.equal(codeBlocks[0].kind, 'code')
assert.equal(codeBlocks[0].text, '<div>a<br>b</div>')

// 6. ArkWeb markdown.html also renders <br> properly (outside inline code) and applies table alignments
const html = readFileSync(
  new URL('../entry/src/main/resources/rawfile/markdown.html', import.meta.url),
  'utf8'
)
const scriptMatch = html.match(/<script>([\s\S]*?)<\/script>/)
assert.ok(scriptMatch, 'markdown.html inline script must exist')

const rootEl = {
  innerHTML: '',
  scrollHeight: 100,
  addEventListener: () => {}
}
const sandbox = {
  document: {
    getElementById: (id) => (id === 'root' ? rootEl : null),
    documentElement: {
      setAttribute: () => {},
      style: { setProperty: () => {} }
    },
    addEventListener: () => {}
  },
  window: {},
  requestAnimationFrame: (fn) => fn(),
  setTimeout,
  clearTimeout
}
sandbox.window = sandbox
vm.runInNewContext(scriptMatch[1], sandbox)
sandbox.window.__orcaRenderMarkdown({
  content: [
    '| 左 | 中 | 右 |',
    '| :--- | :---: | ---: |',
    '| 第一行<br>第二行 | `<br>` | `a | b` |'
  ].join('\n'),
  theme: 'light',
  fontSize: 15,
  renderId: 1
})
assert.ok(rootEl.innerHTML.includes('第一行<br/>第二行'), 'HTML table cell <br> renders as <br/>')
assert.ok(
  rootEl.innerHTML.includes('<code class="inline-code">&lt;br&gt;</code>'),
  'HTML inline code `<br>` stays escaped'
)
assert.ok(
  rootEl.innerHTML.includes('<code class="inline-code">a | b</code>'),
  'HTML table keeps pipe inside inline code in single cell'
)
assert.ok(rootEl.innerHTML.includes('style="text-align:center"'), 'HTML center alignment applied')
assert.ok(rootEl.innerHTML.includes('style="text-align:right"'), 'HTML right alignment applied')

// User-sent bubbles containing ordered/unordered lists, quotes, tables, or code must fill constrained width
assert.equal(markdownNeedsFullBubbleWidth('1. First\n2. Second\n3. Third'), true)
assert.equal(markdownNeedsFullBubbleWidth('- Item A\n- Item B'), true)
assert.equal(markdownNeedsFullBubbleWidth('> Quoted text'), true)
assert.equal(markdownNeedsFullBubbleWidth('```ts\nconst x = 1\n```'), true)
assert.equal(markdownNeedsFullBubbleWidth('| A | B |\n| - | - |\n| 1 | 2 |'), true)
assert.equal(markdownNeedsFullBubbleWidth('Just a short plain message'), false)

console.log('Markdown parser, alignment, and <br> regression checks passed')
