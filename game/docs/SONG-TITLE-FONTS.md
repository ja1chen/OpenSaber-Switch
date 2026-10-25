# Song title font cache handling

`0.3.17-font1` retains the complete bundled Noto CJK SC face and all existing
control font sizes. The stage1, V4 and intro2 PCKs contain identical title font
scripts and original OTF bytes; the V4 adapter does not modify font settings.

The fixed upstream menu contains empty FontFile proxies with serialized zero
metrics and duplicate fallback faces. Previously the title adapter duplicated
those proxies and their caches. The adapter now constructs FontFiles from the
actual face data, replaces empty proxies with a variation of the real fallback,
and deduplicates fallbacks. This can correct Latin spacing relative to the old
proxy path without changing the requested font size.

Menu/pause/catalog titles and the result TextMesh use separate native font
caches, sharing only immutable source bytes. Cached glyph textures/metrics are
never copied from upstream FontFiles. The original OTF is read once and checked
for its pinned size and OpenType header. The pinned engine's
`FontFile::load_dynamic_font` returns OK even after a failed file read, so that
return value alone was insufficient validation.

These are verified source risks, not proof of the reported Switch corruption's
root cause. Neither the old nor new PCK reproduced post-V4 corruption in the
desktop OpenGL check. Do not equate host stability with Switch GPU acceptance.

Regression coverage:

- `ui_font.gd`: complete 44,810-character SC face, local fallback chains, empty
  proxy replacement, real Latin metrics, distinct native UI/result font RIDs,
  and result-cache clearing leaves menu metrics unchanged.
- `title_return.gd`: three V4 play/result/menu cycles using self-authored fixture
  metadata and generated silence, retaining the actual menu/pause font sizes and
  metrics. With a rendering display, compares the three title samples pixel by
  pixel before and after each cycle. Optional `TITLE_RENDER_OUTPUT` saves crops.
  Arcs/chains are removed from this font fixture at runtime to isolate the font
  regression from upstream gameplay geometry; source fixtures remain unchanged.

The source song files and fixed upstream files are not modified.
