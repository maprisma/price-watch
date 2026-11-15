**Make defining a watch a prompt followed by one compact “Start watching” card.** AI handles discovery; the app handles verification and parameters; the user chooses what becomes a watch. The full parameter dialog becomes optional.

### 1. From prompt to active watch

Put **“What would you like to watch?”** above the Watches list. Accept text, a URL or an EAN in the same field.

| Input | Automatic work | User action after submitting |
|---|---|---|
| **“Cordoba C9 Crossover”** | Resolve the exact model and variant, find shops, verify pages, prepare one watch. | **Start watching** on a compact product card. |
| **“A good nylon guitar around 1000 €”** | Find a short list of suitable models, explain their relevant differences, verify offers. | Choose **Watch this** on one product; this also creates its watch. |
| **Pasted product URL** | Preview the page, extract identity and price, prepare the watch. Find additional shops using the discovery work being built. | **Start watching** after seeing the extracted product. |
| **EAN** | Validate the check digit locally, discover pages, require matching product identity. | **Start watching** on the resolved product card. |

For clear inputs: **submit + one confirmation**. With Enter to submit, that is **one mouse click**. A vague wish also needs only one product-selection click after submission, unless clarification is necessary.

The confirmation matters because resolving a name or choosing a recommendation can change **which product** gets monitored. Keep the explicit creation click; remove the mandatory parameter dialog. This changes today’s documented “Save in Define watch” contract and should be recorded explicitly.

After creation, select the new watch and show:

> **Watching Cordoba C9 Crossover**  
> 3 confirmed shop pages · checked just now · next check tomorrow  
> [editable parameter chips] · Undo

Run the normal watch check to establish its baseline. Show background-check status truthfully: if disabled, say **“Checks while the app is closed are off”**, with an enable action. Keep recommendation results available for watching another product.

### 2. Parameters without a questionnaire

Use this precedence: **explicit chip edits → explicit prompt instructions → the named default parameter set**. Copy defaults into the draft so later changes to that set do not silently change existing watches.

Interpret clear phrases:

- **“under 900 €”**: discovery budget ceiling. It becomes an alert threshold only with wording such as **“notify me when it falls below 900 €”**.
- **“delivered within 3 days”**: maximum delivery time.
- **“PayPal”**: required payment method.
- **“for two weeks”**: 14-day watch period.
- **“in Austria”**: Austrian delivery destination, using a matching area.

Do not infer condition, vendor restrictions or unknown-handling preferences beyond explicit wording and defaults. In particular, do not silently accept unknown shipping or payment information.

Show the resulting chips **on the confirmation card and afterwards**:

`Austria · 14 days · Daily · Delivery ≤3 days · PayPal · Any drop · Notify`

Give prompt-derived chips a subtle indicator; provide **All parameters** for the rest. If an existing area contains several countries, selecting it must not erase an explicitly requested Austrian destination.

### 3. Placement, keyboard and voice

The **Watches page** owns the field. The sidebar’s **Ask AI** entry and a bar-menu **New watch…** action focus that same composer; avoid separate creation experiences.

Reuse **Ctrl+K**, the existing microphone and dictation integration. Enter submits; dictation fills the field without submitting automatically. All product choices, chips and confirmation must work by keyboard.

### 4. Graceful failure

- **Ambiguous model or variant:** show a small choice, asking only the unresolved question. Never silently broaden identity.
- **Vague wish:** present recommendations rather than automatically choosing the “best” guitar.
- **Web search unavailable:** try available shop-search discovery; otherwise offer model suggestions, browser searches and pasted URLs. Explain the limitation inline.
- **Nothing verified:** retain the draft and results. Offer another URL or retry. An explicit **Save pending watch** may be available, labelled **“No confirmed pages—price checks cannot start yet.”**
- **Wrong variant, blocked page or missing price:** show the reason; exclude it from confirmed results. Another verified shop can still make the watch usable.
- **Interrupted search:** preserve progress and reuse **Continue checking**, without silently repeating the AI request.

### 5. Minimal implementation

1. Add one composer that routes URL/EAN/text locally.
2. Extend `readRequest` with delivery, payment, duration and explicit alert intent; merge these with the default `ParamSet` into a draft.
3. Reuse `PriceSearch`, persistent sessions, strict identity verification, `preview`/`readProductPage`, trust evidence and the forthcoming Find shops service.
4. Reuse `watchDraft`, adding a compact confirmation card whose button calls the existing watch-save path. Keep `WatchDialog` for advanced editing.
5. Reuse normal checking, scheduling, notifications and dictation. Test parameter precedence, identity ambiguity, explicit creation, duplicate submission and failure recovery.

No files changed.