# CLAUDE.md

Guidance for AI assistants (and humans) working in this repository.

## What this is

The marketing website for **Wayfinder Trucking LLC**, a Florida-based freight
and logistics company. It is a single, self-contained static landing page — no
frameworks, no build step, no dependencies.

## Repository structure

```
.
├── index.html                              # The entire site: markup + inline CSS
└── file_00000000a1b471f886f2f7d962ea14bc.png  # Hero background image
```

That's the whole project. Everything the browser needs is in `index.html`.

## Architecture & conventions

- **Single file.** All markup and styling live in `index.html`. CSS is written
  in one `<style>` block in the `<head>` — there is no external stylesheet and
  no JavaScript.
- **Layout.** A full-viewport `.hero` header (background image + dark
  `.overlay` + centered `.hero-content`) followed by stacked `<section>`
  blocks. Content within sections is grouped into `.card` panels.
- **Design tokens (by convention, not variables):**
  - Background: `#0b0b0b` (page), `#181818` (cards), `#000` (footer)
  - Accent / brand gold: `#d4af37` (headings, call-to-action button)
  - Text: `white`
  - Font stack: `Arial, Helvetica, sans-serif`
- **Brand voice.** Tagline is "Big Loads. Bold Moves." Keep copy professional
  and confident; the company emphasizes reliability, integrity, and safety.
- **Contact.** The single call-to-action is a `mailto:` link to
  `wayfindertruckingllc@gmail.com`. Keep this address in sync if it changes.
- **Hero image.** Referenced by its exact filename. If you replace the image,
  update the `<img src="...">` in `index.html` to match, or keep the same
  filename.

## Development workflow

There is no toolchain to install and nothing to compile.

- **Preview:** open `index.html` directly in a browser, or serve the folder:
  ```
  python3 -m http.server 8000   # then visit http://localhost:8000
  ```
- **Edit:** change the markup and/or the `<style>` block in `index.html`.
- **Test:** verify visually in the browser. The layout uses a responsive
  `viewport` meta tag and percentage-based widths — check that new sections
  still read well on narrow (mobile) widths.

## Git conventions

- Active development branch for AI-assisted work: `claude/claude-md-docs-j3nfmp`.
- Default branch: `main`.
- Write clear, descriptive commit messages. Commit and push only when the work
  is complete.

## When making changes

- Preserve the single-file, dependency-free nature unless the user explicitly
  asks to introduce tooling (a build step, a framework, external CSS/JS).
- Reuse the existing color tokens and `.card` / `.section-title` patterns for
  visual consistency rather than introducing new styles ad hoc.
- Keep new sections in the same structure: a `<section>` with an
  `<h2 class="section-title">` and content wrapped in a `.card`.
