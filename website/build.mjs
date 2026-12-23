import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Marked, Renderer } from 'marked';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.dirname(here);
const dist = path.join(here, 'dist');
const github = 'https://github.com/technologylab-ai/omagma';
const packageDeclaration = await fs.readFile(path.join(repo, 'build.zig.zon'), 'utf8');
const packageVersion = packageDeclaration.match(/\.version\s*=\s*"(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)"/)?.[1];
if (!packageVersion) throw new Error('Missing package version in build.zig.zon');
const base = process.env.OMAGMA_SITE_BASE ?? '/omagma/';
if (!/^\/(?:[a-zA-Z0-9_-]+\/)*$/.test(base)) throw new Error('OMAGMA_SITE_BASE must be an absolute path ending in /');
const siteUrl = new URL(process.env.OMAGMA_SITE_URL ?? 'https://technologylab-ai.github.io/omagma/');
if (siteUrl.protocol !== 'https:' && siteUrl.protocol !== 'http:') throw new Error('OMAGMA_SITE_URL must be HTTP(S)');
if (!siteUrl.pathname.endsWith('/')) siteUrl.pathname += '/';
if (siteUrl.search || siteUrl.hash) throw new Error('OMAGMA_SITE_URL must be a public base URL without query or fragment');
const escape = value => String(value).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const text = html => html.replace(/<[^>]*>/g, '').replace(/&(?:amp|lt|gt|quot|#39);/g, x => ({ '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'" }[x]));
const slug = value => text(value).toLowerCase().replace(/[^\p{L}\p{N}_ -]/gu, '').trim().replace(/ /g, '-');
// Explicit reviewed inputs: an untracked note or screenshot placed next to
// documentation must never silently become a deployment artifact.
const sourceFiles = [
  'README.md', 'AGENTS.md', 'EVIDENCE.md', 'LICENSES/README.md', 'skills/omagma-setup/SKILL.md',
  'docs/release-notes/0.2.5.md', 'docs/release-notes/0.2.6.md', 'docs/release-notes/0.2.7.md', 'docs/release-notes/0.2.8.md', 'docs/release-notes/0.2.9.md', 'docs/release-notes/0.2.10.md', 'docs/release-notes/0.2.11.md', 'docs/release-notes/0.2.12.md', 'docs/release-notes/0.2.13.md', 'docs/release-notes/0.2.14.md', 'docs/release-notes/0.2.15.md', 'docs/release-notes/0.2.16.md', 'docs/release-notes/0.2.17.md', 'docs/release-notes/0.2.18.md', 'docs/release-notes/0.2.19.md', 'docs/release-notes/0.2.20.md',
  'docs/release-notes/0.2.21.md',
  'docs/release-notes/0.2.22.md',
  'docs/ROADMAP.md',
  ...['AGENT-CLI', 'AGENT-SETUP', 'BACKGROUND-REFRESH', 'CALENDAR-EVENTS', 'CALENDAR-PERMISSIONS', 'CALENDAR-SERVICE', 'DEVELOPMENT', 'DISTRIBUTION', 'ENCRYPTION', 'FEATURES', 'INSTALL', 'MACOS', 'MEMORY', 'PRIVACY', 'PROTOCOL', 'README', 'RELEASING', 'SETUP', 'TERMINAL-BACKGROUND', 'TERMINAL-IMPLEMENTATION', 'TERMINAL-PROVIDER-DESIGN', 'TERMINAL-UI-DESIGN', 'TERMINAL-VERIFICATION', 'TERMINAL', 'TRANSPORT', 'TUI-CACHE', 'UI', 'UPDATES', 'VERIFICATION', 'ZIG017-WIKI-FOLLOWUP'].map(name => `docs/${name}.md`),
  ...['terminal-0.2.0', 'terminal-0.2.1', 'terminal-0.2.2', 'terminal-0.2.3-mouse', 'terminal-0.2.3', 'terminal-0.2.4', 'terminal-0.2.5', 'terminal-0.2.6', 'zig-0.17.0'].map(name => `docs/evidence/${name}.md`),
];
// Include only the package's current release in addition to reviewed history;
// unrelated notes in the directory must never become public implicitly.
const currentReleaseNotes = `docs/release-notes/${packageVersion}.md`;
if (!sourceFiles.includes(currentReleaseNotes)) sourceFiles.push(currentReleaseNotes);
sourceFiles.sort();
const routeFor = source => {
  if (source === 'README.md') return 'docs/project/';
  if (source === 'AGENTS.md') return 'docs/agents/';
  if (source === 'EVIDENCE.md') return 'docs/evidence/zig-016-baseline/';
  if (source === 'LICENSES/README.md') return 'docs/licenses/';
  if (source === 'skills/omagma-setup/SKILL.md') return 'docs/setup-skill/';
  if (source === 'docs/README.md') return 'docs/';
  return `${source.slice(0, -3).toLowerCase()}/`;
};
const routes = new Map(sourceFiles.map(source => [source, routeFor(source)]));
if (new Set(routes.values()).size !== routes.size) throw new Error('Duplicate documentation route');
const navGroups = [
  ['Start here', [
    ['docs/README.md', 'Find a task'], ['docs/AGENT-SETUP.md', 'Set up with an agent'],
    ['docs/INSTALL.md', 'Install on Linux'], ['docs/MACOS.md', 'Install on Mac'],
    ['docs/SETUP.md', 'Connect Google'], ['docs/CALENDAR-PERMISSIONS.md', 'Calendar access'],
  ]],
  ['Everyday use', [
    ['docs/TERMINAL.md', 'Mail'], ['docs/CALENDAR-EVENTS.md', 'Calendar'],
    ['docs/FEATURES.md', 'Shortcuts'], ['docs/UI.md', 'Omarchy bar'],
    ['docs/AGENT-CLI.md', 'Agent CLI'], ['docs/UPDATES.md', 'Updates'],
  ]],
  ['Data and privacy', [
    ['docs/PRIVACY.md', 'Privacy'], ['docs/ENCRYPTION.md', 'Encrypted vault'],
    ['docs/TUI-CACHE.md', 'Mail cache'], ['docs/TERMINAL-BACKGROUND.md', 'Background sync'],
    ['docs/BACKGROUND-REFRESH.md', 'Bar refresh'],
  ]],
  ['Reference', [
    ['docs/DEVELOPMENT.md', 'Build from source'], ['docs/ROADMAP.md', 'Roadmap'],
    ['docs/MEMORY.md', 'Memory use'], ['docs/DISTRIBUTION.md', 'Distribution'],
    ['docs/TRANSPORT.md', 'Transport'], ['docs/PROTOCOL.md', 'Bar protocol'],
    ['docs/TERMINAL-IMPLEMENTATION.md', 'Architecture'], ['docs/TERMINAL-UI-DESIGN.md', 'Terminal UI'],
    ['docs/TERMINAL-PROVIDER-DESIGN.md', 'Google services'], ['docs/CALENDAR-SERVICE.md', 'Calendar service'],
    ['docs/VERIFICATION.md', 'Bar tests'], ['docs/TERMINAL-VERIFICATION.md', 'Terminal tests'],
    ['docs/RELEASING.md', 'Releases'], ['docs/ZIG017-WIKI-FOLLOWUP.md', 'Zig findings'],
    ['LICENSES/README.md', 'Licenses'],
  ]],
];
const nav = active => navGroups.map(([label, entries]) => {
  const links = entries.map(([source, name]) =>
    `<li><a href="${base}${routes.get(source)}"${source === active ? ' aria-current="page" class="active"' : ''}>${name}</a></li>`
  ).join('');
  if (label === 'Reference') {
    const open = entries.some(([s]) => s === active);
    return `<details class="nav-group"${open ? ' open' : ''}><summary>${label}</summary><ul>${links}</ul></details>`;
  }
  return `<section class="nav-group"><h2>${label}</h2><ul>${links}</ul></section>`;
}).join('');
const sectionFor = source => {
  if (source.includes('evidence') || source === 'EVIDENCE.md') return 'Historical evidence';
  if (source.includes('release-notes')) return 'Release notes';
  return navGroups.find(([, entries]) => entries.some(([s]) => s === source))?.[0] ?? 'Reference';
};

// Keep detailed engineering contracts and executable agent instructions intact.
// Their web editions answer common questions and link to the complete manual.
const webGuides = new Map([
  ...['AGENT-CLI', 'MEMORY', 'TERMINAL-IMPLEMENTATION', 'TERMINAL-PROVIDER-DESIGN',
    'TERMINAL-UI-DESIGN', 'TERMINAL-VERIFICATION', 'VERIFICATION', 'RELEASING',
    'ZIG017-WIKI-FOLLOWUP', 'CALENDAR-SERVICE'].map(name => [`docs/${name}.md`, name]),
  ['AGENTS.md', 'AGENTS'], ['skills/omagma-setup/SKILL.md', 'SETUP-SKILL'],
]);
async function readSource(file, encoding = 'utf8') {
  const full = path.join(repo, file);
  if (!(await fs.lstat(full)).isFile()) throw new Error(`Expected a regular file: ${file}`);
  return fs.readFile(full, encoding);
}

// Keep dated reports and published release notes intact in the repository.
// Summaries only apply to allowlisted pages. New releases use their own notes.
const archivePath = 'website/guides/archive.json';
const archive = new Map(Object.entries(JSON.parse(await readSource(archivePath))));
for (const source of archive.keys()) {
  if (!routes.has(source) || !['Release notes', 'Historical evidence'].includes(sectionFor(source))) {
    throw new Error(`Unexpected archive page: ${source}`);
  }
}
const publicImages = new Set([
  'assets/omagma-logo.png',
  ...['actions', 'agenda', 'attach', 'compose', 'copy', 'copy-narrow', 'discard', 'discard-narrow',
    'follow', 'help', 'inbox',
    'labels', 'picker', 'review', 'search', 'theme', 'tools'].map(name => `docs/images/omagma-guide-${name}.png`),
  'docs/images/omagma.png',
  'docs/images/omagma-calendar-week.png',
  'docs/images/omagma-calendar-review.png',
  'docs/images/omagma-meeting-reminder.png',
  'docs/images/omagma-mail-invitation.png',
  'docs/images/omagma-social-calendar.png',
  'docs/images/omagma-social.png',
  'docs/images/omagma-social-preview.png',
]);
for (const name of ['omagma-tui.png', 'omagma-tui-below.png', 'omagma-tui-arrivals.png', 'omagma-fetch.png', 'omagma-fetch.gif']) {
  const source = `docs/images/${name}`;
  try {
    if (!(await fs.lstat(path.join(repo, source))).isFile()) throw new Error(`Public image must be a regular file: ${source}`);
    publicImages.add(source);
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
}
const imageRoutes = new Map([...publicImages].map(source => [source, `assets/${path.basename(source)}`]));
const resolveLink = (href, source, image = false) => {
  if (href.startsWith('#')) return href;
  if (/^https?:\/\//i.test(href)) {
    if (image) throw new Error(`Remote image is not allowed: ${source}`);
    return href;
  }
  if (/^mailto:/i.test(href) && !image) return href;
  if (/^[a-z][a-z0-9+.-]*:/i.test(href) || href.startsWith('//')) throw new Error(`Unsupported link protocol in ${source}`);
  const [target, fragment = ''] = href.split('#', 2);
  const canonical = path.posix.normalize(path.posix.join(path.posix.dirname(source), decodeURIComponent(target)));
  if (canonical.startsWith('../') || canonical.startsWith('/')) throw new Error(`Link leaves public repository: ${source}`);
  const suffix = fragment ? `#${fragment}` : '';
  if (routes.has(canonical)) return `${base}${routes.get(canonical)}${suffix}`;
  if (imageRoutes.has(canonical)) return `${base}${imageRoutes.get(canonical)}${suffix}`;
  if (image) throw new Error(`Image outside public allowlist: ${source}: ${canonical}`);
  return `${github}/${canonical === 'LICENSES' ? 'tree' : 'blob'}/main/${canonical}${suffix}`;
};
// The native terminal captures are rendered at double resolution.
const imageSizes = new Map();
for (const [file, url] of imageRoutes) {
  if (!file.endsWith('.png')) continue;
  const bytes = await readSource(file, null);
  if (!bytes.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex'))) throw new Error(`Invalid PNG: ${file}`);
  const scale = file.startsWith('docs/images/omagma-guide-') ? 2 : 1;
  imageSizes.set(base + url, [bytes.readUInt32BE(16) / scale, bytes.readUInt32BE(20) / scale]);
}
const docs = [];
for (const source of sourceFiles) {
  const original = await readSource(source);
  const edition = webGuides.get(source);
  const input = edition ? `website/guides/${edition}.md` : source;
  let markdown = edition ? await readSource(input) : original;
  if (archive.has(source)) {
    const [title] = original.split('\n', 1);
    const release = source.includes('/release-notes/');
    const full = release ? `${github}/releases/tag/v${path.basename(source, '.md')}` : `${github}/blob/main/${source}`;
    const label = release ? 'Full release notes and downloads' : 'Full report on GitHub';
    markdown = `${title}\n\n${archive.get(source)}\n\n[${label}](${full})`;
  }
  const headings = [];
  const counts = new Map();
  let codeNumber = 0;
  let promptNumber = 0;
  const defaults = new Renderer();
  const renderer = new Renderer();
  renderer.heading = function ({ tokens, depth }) {
    const body = this.parser.parseInline(tokens);
    const stem = slug(body);
    const count = counts.get(stem) ?? 0;
    counts.set(stem, count + 1);
    const id = `${stem}${count ? `-${count}` : ''}`;
    headings.push({ depth, id, title: text(body) });
    return `<h${depth} id="${escape(id)}">${body}<a class="heading-anchor" href="#${escape(id)}" aria-label="Link to ${escape(text(body))}"></a></h${depth}>\n`;
  };
  renderer.link = function ({ href, title, tokens }) {
    const url = resolveLink(href, source);
    return `<a href="${escape(url)}"${title ? ` title="${escape(title)}"` : ''}>${this.parser.parseInline(tokens)}</a>`;
  };
  renderer.image = function ({ href, title, text: alt }) {
    const url = resolveLink(href, source, true);
    const size = imageSizes.get(url);
    const dimensions = size ? ` width="${size[0]}" height="${size[1]}"` : '';
    const image = `<img src="${escape(url)}" alt="${escape(alt)}"${dimensions}${title ? ` title="${escape(title)}"` : ''} loading="lazy" decoding="async">`;
    // Use real narrow terminals where shrinking a desktop dialog would make
    // the controls illegible. The link still opens the full desktop image.
    const narrow = url.replace(/\.png$/, '-narrow.png');
    const small = imageSizes.get(narrow);
    if (!small) return image;
    return `<picture><source media="(max-width: 40rem)" srcset="${escape(narrow)}" width="${small[0]}" height="${small[1]}">${image}</picture>`;
  };
  renderer.paragraph = function ({ tokens }) {
    const body = this.parser.parseInline(tokens);
    // Wrap only standalone screenshots, never images inside an existing link.
    if (tokens.length === 1 && tokens[0].type === 'image') {
      const url = resolveLink(tokens[0].href, source, true);
      return `<figure class="guide-shot"><a href="${escape(url)}" title="Open full-size screenshot">${body}</a></figure>\n`;
    }
    return `<p>${body}</p>\n`;
  };
  renderer.code = function ({ text: code, lang = '' }) {
    const language = /^[a-zA-Z0-9_-]+$/.test(lang.trim()) ? lang.trim() : '';
    const id = `code-${++codeNumber}`;
    return `<div class="code-block"><button class="copy-code" type="button" aria-label="Copy code" data-copy="${id}">Copy</button><pre><code id="${id}"${language ? ` class="language-${language}"` : ''}>${escape(code)}\n</code></pre></div>\n`;
  };
  renderer.table = function (token) {
    defaults.parser = this.parser;
    const table = defaults.table(token).replaceAll('<th ', '<th scope="col" ').replaceAll('<th>', '<th scope="col">');
    return `<div class="table-wrap" tabindex="0" role="region" aria-label="Scrollable table">${table}</div>\n`;
  };
  renderer.blockquote = function ({ tokens, text: quote }) {
    const body = this.parser.parse(tokens);
    if (source !== 'docs/AGENT-SETUP.md' || !quote.startsWith('Read AGENTS.md') || promptNumber >= 2) return `<blockquote>${body}</blockquote>\n`;
    const id = `agent-prompt-${++promptNumber}`;
    const label = promptNumber === 1 ? 'Copy read-only setup prompt' : 'Copy terminal setup prompt';
    return `<div class="copyable-prompt"><div class="prompt-controls"><button class="copy-code copy-prompt" type="button" data-copy="${id}" data-copy-prompt aria-label="${label}">Copy prompt</button></div><blockquote id="${id}">${body}</blockquote></div>\n`;
  };
  // Canonical Markdown is reviewed repository content; raw HTML is displayed
  // as text rather than gaining script, iframe or event-handler privileges.
  renderer.html = ({ text: html }) => escape(html);
  renderer.strong = function ({ tokens }) {
    const content = this.parser.parseInline(tokens);
    const label = text(content).toLowerCase();
    const css = /^source only:?$/.test(label) ? ' class="source-only"' : /^experimental:?$/.test(label) ? ' class="experimental"' : '';
    return `<strong${css}>${content}</strong>`;
  };
  const marked = new Marked({ renderer, gfm: true });
  let body = marked.parse(markdown.replace(/^---\n[\s\S]*?\n---\n/, ''));
  // An old report bookmark still points to the exact section of the original.
  if (archive.has(source) && sectionFor(source) === 'Historical evidence') {
    const sections = [...original.matchAll(/^## (.+)$/gm)].map(([, heading]) => {
      const id = escape(slug(heading));
      return `<li id="${id}"><a href="${github}/blob/main/${source}#${id}">${escape(heading)}</a></li>`;
    });
    if (sections.length) body += `<ul>${sections.join('')}</ul>`;
  }
  const title = headings.find(h => h.depth === 1)?.title ?? path.basename(source, '.md');
  const description = `Omagma Gmail and Calendar documentation: ${title}.`;
  docs.push({ source, input: archive.has(source) ? archivePath : input, route: routes.get(source), title, description, headings, body });
}
const template = (content, values) => content.replace(/\{\{([a-z_]+)\}\}/g, (_, key) => {
  if (!(key in values)) throw new Error(`Unknown template slot ${key}`);
  return values[key];
});
const [landing, shell] = await Promise.all(['landing.html', 'docs.html'].map(name => fs.readFile(path.join(here, 'templates', name), 'utf8')));
await fs.rm(dist, { recursive: true, force: true });
await fs.mkdir(path.join(dist, 'assets'), { recursive: true });
await fs.writeFile(path.join(dist, '.nojekyll'), '');
for (const [source, target] of imageRoutes) {
  if (!(await fs.lstat(path.join(repo, source))).isFile()) throw new Error(`Public image must be a regular file: ${source}`);
  await fs.copyFile(path.join(repo, source), path.join(dist, target));
}
for (const name of ['site.css', 'site.js']) await fs.copyFile(path.join(here, name), path.join(dist, 'assets', name));
const common = { base, version: escape(packageVersion), section: 'Omagma', title: 'Omagma — Gmail and Calendar in your terminal', description: 'Use Gmail and Google Calendar in your terminal on Linux or macOS. Keep inboxes separate and see up to three accounts in one week.', body: '', sidebar: '', toc: '', source_url: `${github}/blob/main/README.md` };
const decorate = (html, route) => {
  const canonical = new URL(route, siteUrl).href;
  const social = new URL('assets/omagma-social-calendar.png', siteUrl).href;
  return html.replace('</head>', `<link rel="canonical" href="${escape(canonical)}"><meta property="og:url" content="${escape(canonical)}"><meta property="og:image" content="${escape(social)}"><meta property="og:image:type" content="image/png"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta property="og:image:alt" content="Omagma: Gmail and Calendar in your terminal, with a real combined Week view and fictional demo events"><meta name="twitter:card" content="summary_large_image"><meta name="twitter:image" content="${escape(social)}"><meta name="twitter:image:alt" content="Omagma: Gmail and Calendar in your terminal"><meta name="theme-color" content="#14151c"></head>`);
};
await fs.writeFile(path.join(dist, 'index.html'), decorate(template(landing, common), ''));
for (const doc of docs) {
  const topics = doc.headings.filter(h => h.depth === 2 || h.depth === 3);
  const toc = topics.length < 2 ? '' : `<details class="doc-toc" open>
    <summary>On this page</summary>
    <nav aria-label="On this page"><ul>${topics.map(h =>
      `<li class="toc-depth-${h.depth}"><a href="#${escape(h.id)}">${escape(h.title)}</a></li>`
    ).join('')}</ul></nav>
  </details>`;
  const directory = path.join(dist, doc.route);
  await fs.mkdir(directory, { recursive: true });
  const output = template(shell, { ...common, title: escape(doc.title), description: escape(doc.description), body: doc.body, sidebar: nav(doc.source), toc,
    source_url: `${github}/blob/main/${doc.input}`,
    manual: !webGuides.has(doc.source) ? '' : `<a href="${github}/blob/main/${doc.source}">Full reference on GitHub</a>`, section: sectionFor(doc.source) });
  await fs.writeFile(path.join(directory, 'index.html'), decorate(output, doc.route));
}
await fs.writeFile(path.join(dist, 'search.json'), JSON.stringify(docs.map(doc => ({ title: doc.title, url: `${base}${doc.route}`, section: sectionFor(doc.source), headings: doc.headings.filter(h => h.depth >= 2 && h.depth <= 3).map(h => ({ title: h.title, url: `${base}${doc.route}#${h.id}` })) }))));
await fs.writeFile(path.join(dist, 'site-manifest.json'), JSON.stringify({ base, pages: ['', ...docs.map(d => d.route)], images: [...imageRoutes.values()] }, null, 2));
await fs.writeFile(path.join(dist, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${['', ...docs.map(d => d.route)].map(route => `<url><loc>${escape(new URL(route, siteUrl).href)}</loc></url>`).join('')}</urlset>`);
await fs.writeFile(path.join(dist, 'robots.txt'), `User-agent: *\nAllow: /\nSitemap: ${new URL('sitemap.xml', siteUrl).href}\n`);
console.log(`Built landing + ${docs.length} documentation pages into website/dist (base ${base}).`);
