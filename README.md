# Hashmark website

The landing page for [Hashmark](https://github.com/hashmark-app/hashmark), served by GitHub Pages.
Hand-written HTML and CSS: no framework, no build step and no JavaScript.

## Files

| File | What it is |
| --- | --- |
| `index.html` | The page |
| `style.css` | All styles. Light and dark mode follow `prefers-color-scheme` |
| `404.html` | Self-contained "page not found" page (inline CSS and icon) |
| `img/` | Screenshots as AVIF and WebP in two widths each, with a PNG fallback; the app icon at 64, 128 and 256 px |
| `og.png` | 1200×630 social card for Open Graph and Twitter/X |
| `favicon.ico`, `favicon.svg`, `apple-touch-icon.png`, `icon-192.png`, `icon-512.png`, `site.webmanifest` | Icons |
| `.nojekyll` | Tells GitHub Pages to serve the files as they are |
| `llms.txt` | Summary and links for AI models, in the llmstxt.org format |
| `llms-full.txt` | Plain-text version of the page plus the README's Features, Command line and Security sections |
| `robots.txt` | Allows all crawlers, AI crawlers included, and points to the sitemap |
| `sitemap.xml` | The page, llms.txt and llms-full.txt |

## Deploying

Put these files at the root of the publishing source (for example a `docs/` folder on `main`, or the
root of a `gh-pages` branch), then choose that source under **Settings ▸ Pages**.

All asset paths in `index.html` are relative, so the page works both as a project site
(`https://hashmark-app.github.io/hashmark/`) and at the root of a custom domain.

## Absolute URLs to update when the address changes

A few things have to be absolute. They currently point at the project-site address
`https://hashmark-app.github.io/hashmark/`:

- `index.html`: `<link rel="canonical">`, `og:url`, `og:image`, `twitter:image` and the JSON-LD `url` and `image`
- `llms.txt`, `llms-full.txt`, `robots.txt` (Sitemap line) and `sitemap.xml`
- `404.html`: the favicon and the "Go to the Hashmark home page" link (a 404 page can be served at any
  depth, so relative links would break)

After a custom domain is set up, GitHub redirects the github.io address to it, so these keep working,
but they should be changed to the new domain so link previews show the right address.

## Custom domain (not set up yet)

The domain hasn't been chosen, so there is deliberately **no `CNAME` file** yet. When it is:

1. Add a file named `CNAME` next to `index.html` containing only the domain, for example:

   ```
   hashmark.app
   ```

   (Setting the domain under **Settings ▸ Pages ▸ Custom domain** does the same thing.)
2. At the DNS provider:
   - Apex domain (`hashmark.app`): `A` records to `185.199.108.153`, `185.199.109.153`,
     `185.199.110.153`, `185.199.111.153`, and `AAAA` records to `2606:50c0:8000::153`,
     `2606:50c0:8001::153`, `2606:50c0:8002::153`, `2606:50c0:8003::153`.
   - `www` subdomain: a `CNAME` record to `hashmark-app.github.io`.
3. Verify the domain for the `hashmark-app` organization (**Organization settings ▸ Pages**) to prevent takeovers.
4. Once the certificate is issued, turn on **Enforce HTTPS**.
5. Update the absolute URLs listed above.

## When the app reaches the Mac App Store

In `index.html`, replace both `<span class="btn btn-soon">…</span>` elements with a link to the
listing, for example:

```html
<a class="btn btn-primary" href="https://apps.apple.com/app/idXXXXXXXXXX">Download on the Mac App Store</a>
```

and make "View on GitHub" a secondary button. Apple's official badge artwork and rules are at
<https://developer.apple.com/app-store/marketing/guidelines/>.

## Where the facts come from

Every number on the page comes from the app repository:

- Open times: the "Revised bar (2026-11-30)" table in `docs/benchmarks.md` (10 KB document: warm window
  140 ms, warm preview 145 ms, cold launch 374 ms; 10 MB document: warm preview 197 ms).
- Size: the "Size work, 2026-11-30" table in `docs/benchmarks.md` (12.09 MB on disk, 6.26 MB zipped,
  including the command-line tool).
- Features, live reload (about 50 ms in Release builds, 150 ms limit), the security layers and the command-line examples: `README.md`.
- macOS 14 minimum: `project.yml`.

If the benchmarks are rerun, update the numbers in the "Why" and "Speed" sections and the
measurement note under the speed table.

## Screenshots (none yet, on purpose)

Every app screenshot must match the visitor's color mode: a real light capture in light mode and a real
dark capture of the same view in dark mode, never recolored. No such pairs exist yet, so the page ships
without screenshots. Captures needed, each in light AND dark, of a real document (no benchmark or test text):

1. Hero: the main window in Split view (editor + preview), toolbar visible.
2. Rendering: a Quick Look preview and a Finder thumbnail of the same file.
3. Command line: `hashmark cat` output in a light and a dark terminal.

To add one, export AVIF and WebP for each mode, plus a light PNG fallback, and use:

```html
<picture>
  <source type="image/avif" media="(prefers-color-scheme: dark)" srcset="img/hero-dark-800.avif 800w, img/hero-dark-1400.avif 1400w" sizes="(min-width: 1180px) 1080px, calc(100vw - 40px)">
  <source type="image/webp" media="(prefers-color-scheme: dark)" srcset="img/hero-dark-800.webp 800w, img/hero-dark-1400.webp 1400w" sizes="(min-width: 1180px) 1080px, calc(100vw - 40px)">
  <source type="image/avif" srcset="img/hero-light-800.avif 800w, img/hero-light-1400.avif 1400w" sizes="(min-width: 1180px) 1080px, calc(100vw - 40px)">
  <source type="image/webp" srcset="img/hero-light-800.webp 800w, img/hero-light-1400.webp 1400w" sizes="(min-width: 1180px) 1080px, calc(100vw - 40px)">
  <img src="img/hero-light-1000.png" width="1400" height="…" alt="…">
</picture>
```

The `.shot` styles in `style.css` (rounded corners and shadow) are still there for when they arrive.
