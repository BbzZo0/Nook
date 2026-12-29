// Run after build.mjs. Check public paths under the /Nook/ Pages prefix.
import { readFile, stat } from 'node:fs/promises'
import { strict as assert } from 'node:assert'

const build = new URL('../build/site/', import.meta.url)
const root = 'https://bbzzo0.github.io/Nook/'
for (const dir of ['', 'en/']) {
  const html = await readFile(new URL(dir+'index.html',build),'utf8')
  const ids = [...html.matchAll(/ id="([^"]+)"/g)].map(m => m[1])
  assert.equal(ids.length, new Set(ids).size)
  assert.ok(html.includes(`rel="canonical" href="${root}${dir}"`))
  const data = JSON.parse(html.match(/application\/ld\+json">([^<]+)<\/script>/)[1])
  // The source tree can advance before a public DMG is published.
  const sourceVersion = (await readFile(new URL('../Resources/Info.plist',import.meta.url),'utf8'))
    .match(/<key>CFBundleShortVersionString<\/key>\s*<string>([^<]+)<\/string>/)[1]
  const version = data.softwareVersion
  assert.match(version, /^\d+\.\d+\.\d+$/)
  assert.ok(version.localeCompare(sourceVersion, 'en', { numeric: true }) <= 0)
  const release = 'https://github.com/BbzZo0/Nook/releases/tag/v'+version
  assert.ok(html.includes('href="'+release+'"'))
  assert.equal(data.downloadUrl,`https://github.com/BbzZo0/Nook/releases/download/v${version}/Nook-${version}-arm64-adhoc.dmg`)
  assert.equal(html.split('href="'+data.downloadUrl+'"').length-1, 2, 'Both download buttons')
  assert.ok(html.includes('href="'+data.downloadUrl+'.sha256"'))
  for (const file of ['README.md','README.en.md']) {
    const readme = await readFile(new URL('../'+file,import.meta.url),'utf8')
    assert.ok(readme.includes('href="'+data.downloadUrl+'"'),file+' download')
    assert.ok(readme.includes('DMG · v'+version+')'),file+' version label')
    assert.ok(readme.includes('href="'+release+'"'),file+' release notes')
    assert.ok(readme.includes(']('+data.downloadUrl+'.sha256)'),file+' checksum')
  }
  for (const [,link] of html.matchAll(/ (?:href|src)="([^"]+)"/g)) {
    if (link.startsWith('#')) {
      assert.ok(ids.includes(link.slice(1)),link)
      continue
    }
    const url = new URL(link,root+dir).href
    if (url.startsWith('https://github.com/BbzZo0/Nook')) continue
    assert.ok(url.startsWith(root),url)
    const asset = new URL(url.slice(root.length),build)
    assert.ok((await stat(asset)).size>0,url)
  }
  console.log('Checked '+root+dir)
}
