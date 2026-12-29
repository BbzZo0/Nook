// Interactive mock-up. No system access or real audio.
const $ = selector => document.querySelector(selector)
const island = $('.island')
const panel = $('#panel')
const compact = $('#compact')
const seek = $('#seek')
const pin = $('#pin')
const timer = $('#timer')
const reduce = matchMedia('(prefers-reduced-motion: reduce)')
const tracks = [
  ['Afterglow', 'Dusk Parade', 'afterglow.png', '#64334d', 220],
  ['Blue Hour', 'Mont Lumière', 'alpenglow.webp', '#354780', 187],
  ['Silverline', 'Daybreak', 'dawn.svg', '#316862', 245]
]
let track = 0
let timeout, tick, lastSecond = 0, clockEnd = 0, remaining = 1500
let visible = false
let pointerInside = false
const on = button => button.getAttribute('aria-pressed') === 'true'
const toggle = button => button.setAttribute('aria-pressed', String(!on(button)))
const time = n => [Math.floor(n / 60), n % 60].map(v => String(v).padStart(2,'0')).join(':')

function expand(open) {
  clearTimeout(timeout)
  if (!open) pointerInside = false
  island.dataset.open = String(open)
  panel.inert = !open
  compact.inert = open
  compact.tabIndex = open ? -1 : 0
  compact.setAttribute('aria-expanded', String(open))
}
function collapse() {
  pin.setAttribute('aria-pressed','false')
  expand(false)
  compact.focus({ preventScroll:true })
}
expand(true)
island.addEventListener('pointerenter', e => {
  if (e.pointerType !== 'touch' && !e.buttons && panel.inert) {
    expand(true)
    pointerInside = true
  }
})
// Scrolling to #demo can move the panel past a stationary cursor. Only arm
// automatic collapse after the pointer actually interacts with the panel.
island.addEventListener('pointermove', e => {
  if (e.pointerType !== 'touch' && (e.movementX || e.movementY)) pointerInside = true
})
island.addEventListener('pointerdown', e => { pointerInside = e.pointerType !== 'touch' })
island.addEventListener('pointerleave', e => {
  if (!pointerInside || e.pointerType === 'touch' || e.buttons) return
  pointerInside = false
  timeout = setTimeout(() => {
    if (!on(pin) && !island.matches(':hover') && !panel.querySelector(':focus-visible')) expand(false)
  }, 520)
})
compact.onclick = () => {
  expand(true)
  $('#play').focus({preventScroll:true})
}
$('#fold').onclick = collapse
island.onkeydown = e => { if (e.key === 'Escape') collapse() }
pin.onclick = () => toggle(pin)

function scene(index) {
  expand(true)
  document.querySelectorAll('[data-view]').forEach(btn => {
    btn.setAttribute('aria-pressed',String(btn.dataset.view === index))
  })
  document.querySelectorAll('.pane').forEach((pane,n) => { pane.hidden = n !== Number(index) })
}
document.querySelectorAll('[data-view]').forEach(button => {
  button.onclick = () => scene(button.dataset.view)
})
document.querySelectorAll('.task').forEach(button => {
  button.onclick = () => toggle(button)
})
$('.secondary').onclick = () => {
  pointerInside = false
  expand(true)
  if (!reduce.matches) {
    island.animate([{transform:'translateX(-50%) scale(.94)'},{transform:'translateX(-50%) scale(1)'}],
      {duration:520,delay:250,easing:'cubic-bezier(.2,.9,.3,1.38)'})
  }
}
function position() {
  seek.style.setProperty('--pos', 100 * Number(seek.value) / Number(seek.max) + '%')
  seek.setAttribute('aria-valuetext', time(Number(seek.value)) + ' / ' + time(Number(seek.max)))
}
function change(step) {
  track = (track + step + tracks.length) % tracks.length
  const [title, artist, image, color, duration] = tracks[track]
  $('#track').textContent = title
  $('#artist').textContent = artist
  const cover = $('#cover')
  cover.src = $('link[rel=icon]').href.replace('nook.svg',image)
  $('#compact img').src = cover.src
  if (!reduce.matches) cover.animate([{transform:'scale(.84)',opacity:.4},{transform:'scale(1)',opacity:1}],{duration:320})
  island.style.setProperty('--ink',color)
  seek.max = duration
  seek.value = 0
  position()
}
$('#prev').onclick = () => change(-1)
$('#next').onclick = () => change(1)
seek.oninput = position
$('#play').onclick = e => {
  toggle(e.currentTarget)
  island.dataset.playing = String(on(e.currentTarget))
  runClock()
}
timer.onclick = () => {
  if (on(timer)) remaining = Math.max(1, Math.ceil((clockEnd-Date.now())/1000))
  else clockEnd = Date.now()+remaining*1000
  toggle(timer)
  runClock()
}
function runClock() {
  clearInterval(tick)
  if (!visible || document.hidden) return
  function update() {
    if (on(timer)) {
      const left = Math.ceil((clockEnd-Date.now())/1000)
      if (left <= 0) {
        remaining = 1500
        timer.setAttribute('aria-pressed','false')
      }
      $('#timer span').textContent = time(left > 0 ? left : remaining)
    }
    if (on($('#play')) && !seek.matches(':active') && Date.now()-lastSecond >= 1000) {
      if (seek.valueAsNumber >= Number(seek.max)) change(1)
      else seek.stepUp()
      lastSecond = Date.now()
      position()
    }
    if (!on(timer) && !on($('#play'))) clearInterval(tick)
  }
  lastSecond = Date.now()
  update()
  if (on(timer) || on($('#play'))) tick = setInterval(update,1000)
}
position()
new IntersectionObserver(([entry]) => {
  visible = entry.isIntersecting
  runClock()
}).observe(island)
document.addEventListener('visibilitychange',runClock)

// Hide the count when the public API is unavailable or rate limited.
fetch('https://api.github.com/repos/BbzZo0/Nook', {
  credentials:'omit',referrerPolicy:'no-referrer',signal:AbortSignal.timeout(4500)
}).then(response => response.ok && response.json()).then(data => {
  if (Number.isInteger(data?.stargazers_count)) {
    $('#stars span').textContent = new Intl.NumberFormat('en',{notation:'compact'}).format(data.stargazers_count)
    $('#stars').hidden = false
  }
}).catch(() => {})


const menu = $('#menu')
function menuOpen(open) {
  menu.setAttribute('aria-expanded', String(open))
  $('#links').classList.toggle('visible',open)
}
menu.onclick = () => menuOpen(menu.getAttribute('aria-expanded') !== 'true')
document.addEventListener('click',event => {
  if (!menu.contains(event.target)) menuOpen(false)
})
document.addEventListener('keydown',event => {
  if (event.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') {
    menuOpen(false)
    menu.focus()
  }
})

const copy = $('#copy')
const original = copy.innerHTML
let resetCopy
copy.onclick = async () => {
  const sample = $('.scan span')
  try {
    await navigator.clipboard.writeText(sample.textContent)
    copy.textContent = copy.dataset.done
  } catch {
    const range = new Range()
    range.selectNodeContents(sample)
    window.getSelection().removeAllRanges()
    window.getSelection().addRange(range)
    copy.textContent = copy.dataset.fallback
  }
  clearTimeout(resetCopy)
  resetCopy = setTimeout(() => { copy.innerHTML = original },2000)
}
