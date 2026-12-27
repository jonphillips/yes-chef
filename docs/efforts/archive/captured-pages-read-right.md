# Effort — Captured pages keep their text and photo

Status: Ready
Summary: Captured recipes stop showing codes like `&amp;`, keep their curly quotes, find the photo on pages that load images late, and load from plain `http://` links. No schema change.

Takes `docs/bugs.md` **json-ld-entities**, **http-pages**, **body-image-fallback** and **latin1-curly-quotes**. All in
`YesChefPackage/Sources/YesChefCore/WebRecipeCapture/`, plus one closure in the app. Independent of the other briefs.
Related: [2026-12-24 bug hunt](../../reviews/2026-12-24-bug-hunt.md), galavant #59, jon-platform #399.

## Decisions

1. **JSON-LD text is decoded once, after the JSON is parsed.** In `RecipeJSONLDExtractor.jsonObject(from:)`, on both the
   normal and the salvaged result, walk the values and run each string through SwiftSoup's
   `Parser.unescapeEntities(_, true)`. The `true` matters: it leaves `?a=1&copy=2` in a link alone. Don't decode the raw
   text first, because `&quot;` would break the JSON. Turn a no-break space into a space, so `1&nbsp;cup` still parses as
   a quantity. Leave tags alone.
2. **`http://` is upgraded to `https://` just before a load,** through one helper like galavant's
   `URLHygiene.httpsUpgraded`: `fetchHTML` and `fetchImageData` in `liveValue`, and the `renderHTML` closure in
   `YesChefApp.swift`. The recipe's stored source link stays as it was shared (data preservation rule 4). No App Transport
   Security exception: a site with no HTTPS still fails, and says so.
3. **`srcset` is read as the HTML spec says:** the first token up to white space, minus trailing commas. Galavant's
   `BodyImageExtractor.firstSrcsetURL` has it.
4. **Only `http` and `https` addresses can be photos.** Put that in `RecipeImageFiltering.isRelevant`, so it covers every
   extractor. A `data:` placeholder can't be downloaded anyway.
5. **`data-srcset` is read too.** Today it never is: SwiftSoup returns "" for a missing attribute, not an error, so the
   `??` fallback never runs. Read both attributes.
6. **Latin-1 means Windows-1252,** as in browsers. In `decodedHTML`, when the named encoding is `.isoLatin1`, try
   `.windowsCP1252` first, then Latin-1. The second try matters: five bytes don't exist in Windows-1252.

## What the architect checked (2026-12-26)

On a throwaway prototype:

- `jsonLDEntities…`, `srcsetURLWithAComma…` and `lazyImagePlaceholder…` fail on `main` and pass.
- Also passing: named, numbered and no-break-space entities, a link with `&copy=`, `AT&T` left alone, `data-srcset`, both
  Latin-1 cases in D6, and the link upgrade as a function. No existing capture test changed.
- **In the newest library backup, at most five recipes have a leftover code:** two summaries, one ingredient line, and
  steps in two recipes. That's too few for a repair. Fix them by hand if you meet them.
- Not run: a real load of an `http://` page. iOS blocking it is by reading, and so is the app closure.

## Tests

- `YesChefCoreTests/HuntPageTests.swift` from the review, folded into `WebRecipeCaptureTests` and
  `WebRecipeCaptureImageHydrationTests`.
- Each case listed above, plus: pasted JSON-LD in curly quotes with `&amp;` decodes; a page whose only image is a
  `data:` placeholder has no photo; `http://` upgrades and other schemes don't.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass, and closeout has run.

## Out of scope

- A charset named only in a `<meta>` tag. jon-platform #403 adds it for shared pages in `WebExtractorKit`, and Yes Chef
  has its own decoder. Nobody has reported it here.
- HTML tags inside JSON-LD text.

## Device gate (Jon)

- **captured-pages-read-right:** (risk) TestFlight, iPhone. In Safari, share a recipe whose title or ingredients contain `&` to Yes Chef → the review shows `&`, not a code, and the photo is there.
