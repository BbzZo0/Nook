// node Website/build.mjs — plain static pages, no runtime or install step.
import { cp, mkdir, writeFile } from 'node:fs/promises'
import { icon as i } from './icons.mjs'
import { fileURLToPath } from 'node:url'

const base = 'https://bbzzo0.github.io/Nook/'
const repo = 'https://github.com/BbzZo0/Nook'
const docs = repo + '/blob/main/'
const version = '1.16.2'
const release = repo + '/releases/tag/v' + version
const dmg = repo + `/releases/download/v${version}/Nook-${version}-arm64-adhoc.dmg`
const out = fileURLToPath(new URL('../build/site/',import.meta.url))
await mkdir(out+'en/',{recursive:true})
await cp(new URL('./assets/',import.meta.url),out+'assets/',{recursive:true})

for (const english of [false,true]) {
  const t = (zh,en) => english ? en : zh
  const lang = t('zh-CN','en')
  const root = t('./','../')
  const url = base + t('','en/')
  const title = t('Nook — 免费开源的 Mac 灵动岛，跨屏文件暂存与音乐控制','Nook — Open-source Dynamic Island for Mac')
  const description = t('在 Mac 屏幕顶边切歌、跨显示器暂存文件、识别截图文字、查看待办与 Codex 完成提醒。Nook 用 Swift 和 AppKit 原生开发，有无刘海都能用。','Control music, move files across displays, read text from screenshots and check Codex activity from the top of your Mac. Free and open source, with or without a notch.')
  const logo = `<a class="logo" href="#top" aria-label="${t('回到顶部','Back to top')}"><img width="36" height="25" src="${root}assets/nook.svg" alt="">Nook</a>`
  const download = `<a class="primary" href="${dmg}">${i('apple')}${t('下载 macOS 版','Download for Mac')}</a>`
  const choices = [t('今日待办','Tasks'), t('文件暂存','File shelf'), 'Codex']
  const icons = ['todo','files','codex']
  const controls = (small) => choices.map((name,n)=>`<button data-view="${n}" aria-label="${name}" title="${name}" aria-pressed="${n===0}">${i(icons[n])}${small ? '' : name}</button>`).join('')
  const messages = [
    t('和设计师确认首页配色','Review the homepage colors'),
    t('整理周末的旅行照片','Sort the weekend photos'),
    t('预订周五的车票','Book train tickets')
  ]
  const tasks = messages.map((name,n)=>`<button class="item task" aria-pressed="${n===2}"><span>${i('check')}</span><b>${name}</b></button>`).join('')
  const files = [
    [t('阿尔卑斯山','The Alps')+'.heic','HEIC','3.2 MB'],
    [t('旅行手记','Field notes')+'.pdf','PDF','842 KB'],
    [t('行李清单','Packing list')+'.txt','TXT','2 KB']
  ].map(([name,ext,size])=>`<div class="item"><span class="type">${ext}</span>${name}<small>${size}</small></div>`).join('')
  const sessions = [
    [t('优化面板切换动画','Improve panel transitions'),t('已完成','Done')],
    [t('添加日历同步','Add calendar sync'),'10:24'],
    [t('测试文件拖放','Test file handoff'),'09:12']
  ].map(([name,at])=>`<div class="item">${i('codex')}${name}<small>${at}</small></div>`).join('')
  const help = [
    [t('没有刘海的 Mac 也能用吗？','Does it work without a notch?'),
     t('可以。Nook 位于每块屏幕顶部中央。外接显示器和内置屏幕共用暂存区，进入原生全屏或调度中心时会自动隐藏。','Yes. Nook sits at the top center of each display. All displays share the same shelf. It hides in native full screen and Mission Control.')],
    [t('如何安装？打开时遇到系统提示怎么办？','How do I install the preview?'),
     t(`需要 Apple 芯片 Mac 和 macOS 14 或更高版本，应用界面为简体中文。请先<a href="${dmg}.sha256">下载校验文件</a>，按<a href="${docs}Docs/BUILD.md">安装指南</a>核对 DMG。保存暂存内容并退出旧版，打开 DMG，将 Nook 拖入「应用程序」。预览版采用临时签名，未经 Apple 公证。若 macOS 阻止运行，建议审阅源码后在本机构建。`,
       `The app requires Apple silicon and macOS 14 or later. The interface is in Simplified Chinese. Download the <a href="${dmg}.sha256">checksum</a> and <a href="${docs}Docs/BUILD.md">verify the DMG</a>. Save temporary items and quit older copies, then open the DMG and drag Nook into Applications. This preview is ad hoc signed and has no Apple notarization. If macOS blocks it, review the source and build locally.`)],
    [t('剪贴板和文件会保存在哪里？','Where do my files and clipboard history go?'),
     t('文件暂存只记录原文件的位置。剪贴板历史默认开启，文字和图片分别存放在内存中，退出应用后清空。复制敏感信息前请在托盘中暂停。','The shelf keeps references to your files. Clipboard history is on by default. It keeps text and images in memory until you quit. Pause history before copying sensitive information.')],
    [t('哪些功能需要权限？','Which permissions does Nook need?'),
     t('日历、提醒事项、镜子和实时音柱会用到相应的系统权限。启用同步后，删除关联待办也会删除系统提醒。Codex 提醒读取本机客户端的会话索引，可在菜单栏中关闭。','Calendar, Reminders, the camera mirror and audio levels use the corresponding macOS permissions. When sync is enabled, deleting a linked task also deletes the reminder. Codex notifications read the local session index and can be switched off in the menu bar.')+` <a href="${docs}PRIVACY.md">${t('查看隐私说明','Privacy details')}</a>`]
  ]
  const name = t('Nook 交互演示','Interactive preview of Nook')
  const playLabel=t('模拟播放或暂停','Simulate play or pause')
  const page = `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<meta name="description" content="${description}">
<link rel="canonical" href="${url}">
<link rel="alternate" hreflang="zh-CN" href="${base}">
<link rel="alternate" hreflang="en" href="${base}en/">
<link rel="alternate" hreflang="x-default" href="${base}">
<meta property="og:type" content="website">
<meta property="og:url" content="${url}">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta property="og:image" content="${base}assets/nook-social.png">
<meta property="og:image:alt" content="${t('Nook 的音乐与待办面板','Music and tasks in an open Nook panel')}">
<meta name="twitter:card" content="summary_large_image">
<meta name="theme-color" content="#050508">
<link rel="icon" href="${root}assets/nook.svg">
<link rel="preload" as="image" href="${root}assets/alpenglow.webp">
<link rel="stylesheet" href="${root}assets/style.css">
<script src="${root}assets/app.js" defer></script>
<script type="application/ld+json">${JSON.stringify({
  '@context':'https://schema.org','@type':'SoftwareApplication',name:'Nook',
  operatingSystem:'macOS 14+',applicationCategory:'UtilitiesApplication',
  inLanguage:'zh-CN',description,softwareVersion:version,url,downloadUrl:dmg,
  offers:{'@type':'Offer',price:0,priceCurrency:'USD'},license:docs+'LICENSE'
})}</script>
</head>
<body id="top">
<header>
  <nav class="wrap" aria-label="${t('主导航','Main navigation')}">
    ${logo}
    <div class="navlinks" id="links">
      <a href="#features">${t('功能亮点','Features')}</a>
      <a href="#faq">${t('常见问题','FAQ')}</a>
      <a href="${docs}Docs/${t('Guide.zh-CN','BUILD')}.md">${t('使用手册','Install guide')}${i('arrow')}</a>
    </div>
    <div class="meta">
      <a class="lang" href="${t('./en/','../')}" lang="${t('en','zh-CN')}">${i('globe')}${t('EN','中文')}</a>
      <a class="git" href="${repo}" aria-label="Nook · GitHub">${i('github')}<span>GitHub</span><small hidden id="stars">${i('star')}<span></span></small></a>
      <button id="menu" aria-label="${t('导航菜单','Navigation menu')}" aria-controls="links" aria-expanded="false"><span></span><span></span></button>
    </div>
  </nav>
</header>
<main>
  <section class="hero" aria-label="Nook">
    <div class="intro">
      <h1>Nook</h1>
      <p>${t('把音乐、文件和待办，收进 Mac 灵动岛。','Music, files and tasks in a Dynamic Island for Mac.')}</p>
      <div class="actions">
        ${download}
        <a class="secondary" href="#demo">${i('play')}${t('交互演示','Try the demo')}</a>
      </div>
      <a class="version" href="${release}">${t(`v${version} 预览版 · 未公证　｜　Apple 芯片 · macOS 14+`,`v${version} · Unnotarized preview · Apple silicon · macOS 14+`)}</a>
    </div>
    <figure id="demo" aria-label="${name}">
      <div class="display">
        <div class="desktop">
          <div class="menubar" aria-hidden="true">
            <div>${i('apple')}<strong>${t('访达','Finder')}</strong><span>${t('文件','File')}</span><span>${t('编辑','Edit')}</span><span>${t('显示','View')}</span><span>${t('前往','Go')}</span><span>${t('窗口','Window')}</span></div>
            <div>${i('battery')}${i('wifi')}${i('search')}${i('cc')}<span>${t('6月21日 周五','Fri Jun 21')}</span>  9:41</div>
          </div>
          <div class="island" data-open="true" data-playing="true">
            <button id="compact" aria-expanded="true" aria-controls="panel" aria-label="${t('展开灵动岛','Expand Nook')}" tabindex="-1">
              <img src="${root}assets/afterglow.png" alt=""><span class="levels"><i></i><i></i><i></i><i></i><i></i></span>
            </button>
            <div id="panel">
              <div class="song">
                <img id="cover" src="${root}assets/afterglow.png" alt="">
                <div aria-live="polite"><b id="track">Afterglow</b><small id="artist">Dusk Parade</small></div>
                <div class="transport">
                  <button id="prev" aria-label="${t('上一首','Previous track')}">${i('next')}</button>
                  <button id="play" aria-label="${playLabel}" aria-pressed="true">${i('pause')}${i('play')}</button>
                  <button id="next" aria-label="${t('下一首','Next track')}">${i('next')}</button>
                </div>
              </div>
              <input type="range" id="seek" min="0" max="220" value="94" aria-label="${t('播放进度','Playback position')}">
              <div class="tools">
                <div class="tabs" role="group" aria-label="${t('切换面板','Switch panels')}">${controls(true)}</div>
                <button id="timer" aria-pressed="false" aria-label="${t('开始或暂停专注计时','Start or pause focus timer')}">${i('timer')}<span>25:00</span></button>
                <button id="pin" aria-pressed="false" aria-label="${t('固定展开','Pin open')}" title="${t('固定展开','Pin open')}">${i('pin')}</button>
                <button id="fold" aria-label="${t('收起灵动岛','Collapse Nook')}" title="${t('收起灵动岛','Collapse Nook')}">${i('chevron')}</button>
              </div>
              <div class="pane">${tasks}</div>
              <div class="pane" hidden>${files}</div>
              <div class="pane" hidden>${sessions}</div>
            </div>
          </div>
        </div>
      </div>
      <figcaption>
        <div class="chooser" role="group" aria-label="${t('选择演示','Demo scenes')}">${controls(false)}</div>
        <p>${t('试试切歌、勾选待办或收起面板。演示使用示例数据，无声音。','Skip a track, check a task or collapse the panel. Silent demo with sample data.')}</p>
      </figcaption>
    </figure>
  </section>
  <section class="features wrap" id="features">
    <h2>${t('少切几次窗口。','Right where you need it.')}</h2>
    <div class="grid">
      <article class="files">
        <h3>${t('跨屏拖放','Across displays')}</h3>
        <p>${t('把文件拖到屏幕顶边，切到另一块显示器，再拖进目标应用。按空格就能预览。','Drop a file at the top edge. Switch displays, then drag it into another app. Press Space to preview.')}</p>
        <div class="papers" aria-hidden="true"><div>PDF</div><div></div><div></div></div>
      </article>
      <article class="agent">
        <div aria-hidden="true">${i('codex')}<span>${i('check')}</span></div>
        <h3>${t('Codex 有了回音','When Codex finishes')}</h3>
        <p>${t('任务完成时，屏幕顶边亮起对勾。展开选择会话，直接回到那段对话。','A checkmark appears when a task finishes. Choose the thread in Nook to jump back into Codex.')}</p>
      </article>
      <article class="power">
        <h3>${t('轻装常驻','Small footprint')}</h3>
        <p>${t('用 Swift 和 AppKit 原生构建。面板收起时，主程序与音乐助手合计物理内存中位数。','Built with Swift and AppKit. Median physical memory for the app and music helper with the panel closed.')}</p>
        <strong>23.05 <span>MiB</span></strong>
        <a href="${docs}Docs/Nook-1.13.6-Performance.md">${t('单台 Mac · 30 秒实测','One Mac · 30-second test')}${i('arrow')}</a>
      </article>
      <article class="ocr">
        <div class="scan"><span>Alpine light</span><button id="copy" aria-live="polite" data-done="${t('已复制','Copied')}" data-fallback="${t('已选中文字','Text selected')}">${i('scan')}${t('复制文字','Copy text')}</button></div>
        <h3>${t('让截图变成文字','Text from a screenshot')}</h3>
        <p>${t('复制图片后，在截图暂存里识别文字、贴屏或拖出图片。复制的文字和链接单独存放。','Copy an image to the screenshot shelf. Extract text, pin it to your screen or drag it out. Text and links stay separate.')}</p>
      </article>
    </div>
  </section>
  <section class="faq wrap" id="faq">
    <h2>${t('常见问题','Good to know.')}</h2>
    <div>${help.map(([q,a])=>`<details><summary>${q}${i('plus')}</summary><p>${a}</p></details>`).join('\n')}</div>
  </section>
  <section class="get" id="download">
    <h2>${t('在 Mac 上体验 Nook。','Make room for Nook.')}</h2>
    <p>${t('免费开源 · 简体中文界面 · 支持 Apple 芯片','Free and open source · Chinese interface · Apple silicon')}</p>
    ${download}
    <p class="notice">${t('预览版未经 Apple 公证，macOS 可能阻止打开。','This preview is not notarized. macOS may block it.')} <a href="${docs}Docs/BUILD.md">${t('校验与安装','Verify and install')}${i('arrow')}</a></p>
  </section>
</main>
<footer class="wrap">
  ${logo}
  <div><a href="${repo}">GitHub</a><a href="${docs}PRIVACY.md">${t('隐私与权限','Privacy')}</a><a href="${repo}/issues">${t('反馈问题','Feedback')}</a><a href="${docs}LICENSE">MIT</a></div>
</footer>
</body></html>`
  await writeFile(out+t('','en/')+'index.html',page)
}
await writeFile(out+'sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>${base}</loc></url>
  <url><loc>${base}en/</loc></url>
</urlset>`)
