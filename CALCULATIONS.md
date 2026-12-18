# How Ainsi calculates your numbers

**All calculations in Ainsi are estimates. Nothing in the app replaces medical advice.** This applies to food and portion estimates, targets, calories left, the nutrition score, trends, forecasts and weekly suggestions. AI can make mistakes. Check the food, portion, units and label before saving. Consult a healthcare professional before making medical decisions.

## Where your data goes

**On your iPhone.** You can set a goal, log a meal by hand and review your diary without a ChatGPT account. The app calculates targets, scales portions, adds up nutrition, scores days and estimates weight trends locally. The developer has no server that receives your diary, photos or AI requests. Your data is still stored and some features communicate with other services.

- **Apple.** When available, your private iCloud database automatically syncs diary entries, manual weights, targets, reviews, favourites, saved products, draft text, analysis results and country. Reviews may include dated weights or nutrition summaries derived from Health. Draft photos and sign-in credentials stay out of this sync. Photos are kept on this device until you log or discard the draft. Connecting Apple Health separately can import or write data according to your choices. Widgets and an optional paired Apple Watch use a summary that can include Health figures.
- **OpenAI.** If you sign in with ChatGPT, your phone communicates directly with OpenAI. Food analysis requires separate permission in versions with Analysis permissions. The next section details exactly what can be sent. AI requests use your ChatGPT allowance or eligible credits.
- **Other destinations.** A barcode lookup can send the code to Open Food Facts. Nearby restaurant search uses Apple Maps with your permission. Opening a website contacts that site. Sharing a food file or diagnostics sends a copy to a destination you choose. Apple can provide beta feedback and diagnostics through TestFlight.

See the [Privacy Policy](PRIVACY.md) for storage, deletion, permissions and contact details. In versions with a **Before you start** screen, confirming both notices saves their version and date in local preferences shared with the iPhone widgets. A paired watch can receive the version with the summary. Accepting these notices grants no AI or Health permission.

Check [CloudSync](App/CloudSync.swift), [HealthService](App/HealthService.swift), [widgets](App/AinsiDaySnapshot.swift), [Watch](Watch/PhoneWatchSession.swift), [food files](App/SharedFood.swift) and [diagnostics](App/AnalysisDiagnostics.swift) for the implementation.

**Find a calculation** · [AI requests](#what-goes-to-openai) · [Starting targets](#starting-calories-and-weight) · [Macros](#protein-fat-carbs-and-fibre) · [Portions and fluids](#portions-daily-totals-and-fluids) · [Score](#how-the-score-works) · [Weight and reviews](#weight-trends-and-weekly-reviews) · [Forecasts](#why-two-forecasts-can-give-different-dates)

## What goes to OpenAI

### Sign-in and permission

Sign-in uses the browser and OpenAI’s authorisation service at `auth.openai.com`. The app stores tokens and account and installation identifiers in this iPhone’s Keychain, along with your email if provided. Requests to OpenAI use HTTPS with a bearer token for the model list and response endpoint. The analysis session uses an ephemeral network configuration and rejects redirects. [AuthProtocol](App/AuthProtocol.swift), [Auth](App/Auth.swift) and [AuthBrowser](App/AuthBrowser.swift) contain the sign-in, refresh and sign-out logic.

After sign-in, the app can request available models with `GET https://api.openai.com/v1/models`. **Test connection** sends a fixed prompt asking for “OK”. Neither request includes your food, photos or saved instructions. Signing in alone does not upload meals.

Permission to send meal details covers future requests. You can decline and log manually. **Settings → ChatGPT → Analysis permissions** lets you withdraw it. This disables automatic filling and cancels active food requests on the phone. Finishing analysis in the background is a separate option, off by default. Leaving the app without it cancels the local request. Turning these options off or signing out cannot recall data already received. See [AnalysisConsent](App/AnalysisConsent.swift) and [OpenAI’s privacy policy](https://openai.com/policies/privacy-policy/).

### Meal analysis, labels and corrections

The app sends a JSON request to `POST https://api.openai.com/v1/responses`. A normal analysis streams a single model response. The request contains a model ID, app instructions, a structured output schema, a user message with text and any images, and optional web search settings. `stream: true` requests incremental output. `store: false` requests that the response not be stored for later retrieval. It does **not** guarantee zero retention by the provider.

- **Text.** The message includes the meal note, restaurant, city, country and website, plus non-empty saved instructions. For example, the text component for a fictional meal could be `{"note":"One apple","restaurant":"","city":"","country":"GB","website":""}`. This example omits the surrounding request and authentication.
- **Photos.** Up to five selected JPEGs are embedded as Base64 data URLs. Base64 is an encoding. OpenAI receives the image content. [Receipt processing](App/CaptureDraft.swift) uses on-device text recognition to crop certain recognised receipts. It can send the entire supplied image if the layout is unfamiliar. Crop names, payment details, faces, addresses and other private content yourself.
- **Label photo.** A [label scan](App/BarcodeProduct.swift) can send the label photos, region, optional product text and specific reading instructions through the same analysis path. The app expects a single identifiable product. Estimating energy from a label requires the three printed macronutrients.
- **Corrections.** The app can include a `correction` object with the selected food record, its ID, name, nutrition, servings, portion multiplier, ingredients, notes, source and other stored fields, the new comment, previous comments and summary. A draft can resend its photos, description and context. A saved entry correction uses the food and its context without the original draft photos.
- **Scope.** The ordinary meal request has no automatic fields for your whole diary, weight history, calorie goal, age, height, sex or Health history. Any text, images, product or food record you include can itself reveal health or other private information.

**Model and search.** A preferred model must be available for the input. Automatic selection currently prefers `gpt-6.1-terra`, then an available model ending in `-sol`, then the first compatible choice. The available list can change. With search enabled, the request offers external web search. A restaurant, its website, a venue in the food being corrected, or the Always setting requires search. The instructions also ask the model to search for recognisable brands and menus and to exclude private details from queries. Instructions cannot guarantee this. Turning off search in **Settings → Model & instructions** still sends the analysis to OpenAI.

### Missing nutrients after a scan

For manual or automatic filling, the app sends a separate request about one product. This includes its name, ingredients, original serving count, quantity normalised to one, total grams or volume when available, portion text when needed, energy, nutrients, existing estimates and rejected fields. This path excludes images, saved instructions and web search. It prefers the first available `-sol` model, falling back to the first compatible model. It skips direct Health entries and requires a name and calories. The returned item must match the name, quantity, energy and measurements. The absolute difference for each supplied measurement and calorie value must be below 0.001. Existing values take priority.

### How a response becomes a diary entry

The model estimates what the food is, its quantity, ingredients and nutritional values. Its internal inference is external to this repository and cannot be reproduced by a fixed formula. Two analyses of the same photo can disagree. App code supplies the prompts, checks the result and performs the arithmetic described below.

1. [Analyzer](App/Analyzer.swift) builds the request, reads streamed events, previews recognised items and validates finished results against [MealSchema](App/MealSchema.swift). A preview does not log food.
2. The standard prompt asks for totals across the original quantity. It distinguishes portions, pieces and fractional servings. It asks the model to identify estimated fields and sources. Basic limits include 0–50,000 kcal and 0–10,000 g for each major nutrient. A value inside a bound can still be wrong.
3. A label claim requires an image. A menu or official source must pass checks including a completed search, a matching HTTPS source in the search results and compatible venue information. An unverified citation, a changed recipe, a conflict or a different market can cause estimates or discarded published extras. Values per 100 g or 100 mL require corresponding explicit measurements. Read the individual estimates even when a product or menu was identified.
4. [Capture](App/Capture.swift) and [FoodDraft](App/FoodDraft.swift) let you review and change the result before logging. The app stores the saved values, so later totals can be computed without sending the diary back to OpenAI.

## Starting calories and weight

The calculator uses age in whole years, height in centimetres, current weight in kilograms, a sex coefficient and usual activity. Age, height, sex and activity are temporary inputs. The saved plan can include the resulting maintenance estimate, planning or maintenance weight, goal, pace and nutrient targets. Entering a planning weight creates no weigh-in. You choose the target weight. The app does not calculate an ideal body weight.

The estimate is for adults. Skip it during pregnancy or breastfeeding. The supported input limits (18–120 years, 100–250 cm, 35–350 kg) are software checks. The original [Mifflin–St Jeor study](https://pubmed.ncbi.nlm.nih.gov/2305711/) involved adults aged 19–78. Reliability outside the studied population is uncertain. Activity multipliers and plan limits are app assumptions. The [NIDDK planner](https://www.niddk.nih.gov/bwp) describes similar exclusions for adult weight planning and uses its own model.

1. **Resting energy.** For weight `W`, height `H` and age `A`, estimate kcal/day as `R = 10 × W + 6.25 × H − 5 × A + S`. The coefficient `S` is +5 for male or −161 for female. You can skip this calculation or enter targets manually.
2. **Maintenance.** Multiply the unrounded `R` by 1.4 (sedentary), 1.6 (lightly active), 1.8 (active) or 2.0 (very active). Round to the nearest whole kcal to get `M`. Estimates outside 1,500–5,000 kcal/day are unavailable.
3. **Weight direction.** Maintenance uses zero adjustment. For loss or gain choose a goal on the appropriate side of your starting weight and a weekly pace `p` in kg. The daily adjustment is `min(7,700 × p / 7, 0.15 × M)`. Subtract it for loss or add it for gain. The result must be within the calorie range. Round the target to the nearest 10 kcal. Further limits for the selected weight and pace are below.
4. **Example.** With age 30, height 180 cm, weight 77 kg, the male coefficient and light activity, `R = 1,750` and `M = 1,750 × 1.6 = 2,800`. At 0.2 kg/week the adjustment is 220 kcal/day. That gives 2,580 for loss towards 75 kg, 2,800 for maintenance around 77 kg, or 3,020 for gain towards 79 kg. These numbers illustrate the formulas.

[StartingMaintenance](App/WeeklyPlan.swift), [GoalTiming](App/GoalSetup.swift), [IntakePace](App/WeightHistory.swift) and [plan tests](Tests/WeeklyPlanTests.swift) show the arithmetic and limits. Manual calorie targets are fixed until you change them. You may leave nutrients blank.

## Protein, fat, carbs and fibre

For a daily target of `E` kcal, protein `P`, fat `F` and carbohydrate `C` in grams account for `4P + 9F + 4C` kcal. Fibre is tracked separately. The default fibre guide is 30 g. Keeping a fibre field blank in a manual starter plan leaves it unset. Grams are generally rounded to 0.1 g. For the formulas below `clamp(x, low, high)` keeps x within the two bounds.

- **Balanced.** Use `P = 1.6 × reference kg` when a recorded reference is available and the rounded protein provides 10–35% of energy. Otherwise use `P = 0.20 × E / 4`. A planning weight alone is not a recorded reference. The first-run questionnaire uses the percentage fallback. With `R = E − 4P`, fat energy `K = clamp(0.30E, max(0.20E, R − 0.65E), min(0.35E, R − 0.45E))`. Then `F = K / 9` and `C = (R − K) / 4`.
- **Example.** At 2,580 kcal without a recorded reference, Balanced gives 129 g protein, 86 g fat and 322.5 g carbs. Using a 77 kg reference for a new split gives 123.2 g protein, 86 g fat and 328.3 g carbs. A weight-based target freezes the reference and grams at confirmation.
- **High protein.** Start with `P = 0.30 × E / 4`. If weight is available cap this at 2 g/kg, rounded down to a tenth. Use `K = max(0.25E, R − 0.65E)`, then calculate fat and carbs as above.
- **High carb.** Use `P = 0.20 × E / 4` and `K = max(0.20E, R − 0.65E)`. Convert the remaining calories as above.
- **Existing targets.** A complete split normally keeps protein fixed and scales both fat and carbs by `(new E − 4P) / (9F + 4C)`. With locks, subtract energy from locked grams and distribute the remaining energy proportionally to the preferred unlocked amounts. One free nutrient gets the remainder. The app declines infeasible changes. With all three locked the tolerance is 0.85 kcal.
- **Manual input.** Each nutrient can be blank or 0–1,000 g. The preview checks the absolute difference between rounded macro energy and target against 1 kcal when all three macros are entered. A partial set can leave energy unallocated but cannot exceed the target by more than 1 kcal. Without a calorie target the guide can still calculate protein from a valid reference weight. The editor’s guide marks use 0.8 and 1.6 g/kg protein, 20–35% of energy from fat and 45–65% from carbs.

See [NutrientGuide, MacroPreset and WeeklyPlan](App/WeeklyPlan.swift), [manual targets](App/GoalSetup.swift), [weekly review](App/WeeklyReview.swift) and [dietary reference tables](https://www.canada.ca/en/health-canada/services/food-nutrition/healthy-eating/dietary-reference-intakes/tables/reference-values-macronutrients.html). These are general references. Individual needs vary.

## Portions, daily totals and fluids

### How a portion changes the numbers

Each diary item stores calories and nutrients for its full original quantity. For a portion, Ainsi calculates `m = amount eaten ÷ original amount` in the same units, then multiplies each available value by `m` once. Ingredient breakdowns add no extra calories. Calories are stored independently of the macros.

The original quantity is the serving count (default 1) times the grams, millilitres or pieces per serving. One ounce is 28.349523125 g. A 100 g or 100 mL unit divides the corresponding quantity by 100. The original is always 100%. Changing units preserves the portion. The editor accepts `0.0001 ≤ m ≤ 10`.

For example, two 40 g pieces contain 320 kcal, 8 g protein and 120 mg calcium together. Eating 60 g gives `m = 60 ÷ 80 = 0.75`, so the diary adds 240 kcal, 6 g protein and 90 mg calcium. Editing the 60 g portion to 210 kcal sets the full 80 g value to `210 ÷ 0.75 = 280 kcal` for future adjustments.

See [Portions](App/Portions.swift) and [FoodDraft](App/FoodDraft.swift).

### Barcode nutrition

Ainsi validates the product code and checks the saved product on the phone first. On a cache miss it looks up the code in Open Food Facts. Saving a scanned item updates the saved product at its original quantity.

- Ainsi uses valid per-serving values when the source specifies that basis or only supplies energy per serving. For values per 100 g or 100 mL it multiplies by `serving size ÷ 100` in matching units, defaulting to 100 g or 100 mL if the serving size is unavailable.
- Energy comes from kcal, then `kJ ÷ 4.184`. Only if both bases lack energy can the barcode parser estimate `kcal = 4 × (protein g + carbohydrate g) + 9 × fat g`. It requires all three amounts.
- The parser converts grams to milligrams (×1,000) for sodium, calcium, potassium, iron, magnesium and caffeine, and to micrograms (×1,000,000) for vitamins D and B12. If sodium is missing, it uses `sodium mg = salt g × 400`.

See [BarcodeStore](App/BarcodeStore.swift), [Capture](App/Capture.swift) and [BarcodeProduct](App/BarcodeProduct.swift).

### Which entries count

For each local calendar day, Ainsi combines individual diary entries with eligible Ainsi meals synced through Apple Health. Plain water is excluded from nutrition. Even one food entry takes precedence over the **entire** external Health total for that day, including fields the entry lacks.

If there are no food entries and Health import is enabled, Ainsi sums calories, protein, fat, carbohydrate and fibre from one Health source. A sole source is selected automatically. With several sources, import waits for a valid selection.

For each nutrient, the diary sums the available portion values before display rounding. Explicit sodium and saturated fat take precedence, followed by published nutrient values, then estimates. A completed analysis of extra nutrients lists only nonzero amounts, so omitted fields in that set count as estimated zeros. A rejected field stays unknown until replaced. Positive free sugars give a lower bound when total sugars are missing.

- **—** means no value is available. **≥** marks a sum with missing entries, a lower bound or a day marked incomplete.
- With a complete amount and a target, `left = target − intake`. Above target, `over = intake − target`. Partial or unknown intake leaves the balance unknown.
- The diary’s weekly average divides each nutrient sum by the number of recorded or fasting days with a value for that nutrient. Partial values count and mark the average as partial. Days marked incomplete, unlogged or unresolved are excluded. Fasting counts as zero. Today’s empty running count can start at zero without recording a fast.

From 04:00 local time, Ainsi can ask about yesterday if its calories are below half the mean of available daily totals over the seven days before yesterday. It needs at least one known day. If yesterday is empty and unresolved, this check alone treats it as zero, unless a Health source selection is pending.

See [Diary](App/Diary.swift), [HealthModels](App/HealthModels.swift), [DietQuality](App/DietQuality.swift) and [Overview](App/Overview.swift).

### Fluids

Let `Q` be the sum of quick water entries in mL. For each individual item, let `w` be its plain water and `f` its total drink volume before portion scaling. Missing volumes contribute zero. A serving measured in mL alone does not identify a drink.

- `water = Q + Σ(m × w)`
- `fluids = Q + Σ(m × max(w, f))`
- `other drinks = max(0, fluids − water)`
- `left = max(0, goal − fluids)`

Plain water counts once, including on fasting days. The adjustable goal defaults to 2,000 mL. Turning it off hides the progress bar.

See [Diary](App/Diary.swift) and [Hydration](App/Hydration.swift).

## How the Score works

Ainsi calculates the Score on your device. It uses five fixed adult references, independent of your personal goals. Each contributes up to 20 points. The Score has no clinical validation.

### One day

[The diary](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Diary.swift#L672) combines local and synced meals, excludes plain water and falls back to the Apple Health nutrition total if no meals remain. Ainsi multiplies amounts by each entry’s portion multiplier, then adds them up **before** applying daily caps.

| Measure | Full 20 points | How Ainsi calculates the daily amount |
| --- | --- | --- |
| Fruit & veg | ≥ 400 g equivalent | Fruit and vegetables + `min(cooked pulses g, 80) + min(juice and smoothies ml, 150) × 80 / 150`. One portion is 80 g, or 30 g dried. The base excludes potatoes and other starchy staples. Pulses, juice and smoothies enter only through the capped terms. |
| Fibre | ≥ 30 g | Sum of the fibre entries |
| Salt | ≤ 6 g | Sodium in mg ÷ 400 |
| Free sugars | ≤ 30 g | Added sugars and sugars from honey, syrups, juices, smoothies and fruit purées. Excludes sugars naturally present in whole fruit and plain milk. |
| Saturated fat | ≤ 10% of energy | `900 × saturated fat g / kcal` as a percentage, using 9 kcal/g |

For an amount `x` and reference `T`, a minimum earns `20 × min(1, x / T)`. A maximum earns `20 × min(1, max(0, 2 − x / T))`, falling to zero at twice the limit. Add the five results.

**[Worked example](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/Tests/QualityTests.swift#L194)** — [The test meal](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/Tests/QualityTests.swift#L86) has 240 g of produce, 160 g of pulses and 300 ml of juice. This counts as 240 + 80 + 80 = 400 g. With 30 g of fibre, 2,400 mg of sodium (6 g of salt), 25 g of free sugars and 20 g of saturated fat in 2,000 kcal (9%), the score is 100. Changing only sodium to 4,800 mg gives 12 g of salt and zero salt points. The score becomes 80.

### Estimates and gaps

Direct sodium and saturated fat entries take priority, followed by recorded values and then estimates. An omitted nutrient in a completed AI `quality` list counts as **estimated zero**. A model omission can therefore affect the score. Missing fibre, rejected or cleared values and amounts without a source stay unknown. If total sugars are missing, positive free sugars give a lower bound only.

[Input checks](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/MealSchema.swift#L18) accept per-entry estimates from zero through 10,000 in each field’s units, with exceptions for sodium, potassium and calcium (100,000 mg), ultra-processed energy (50,000 kcal), iron (1,000 mg), vitamin D (1,000 µg) and alcohol (500 units). [Consistency checks](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/DietQuality.swift#L298) reject amounts exceeding a known total by more than `0.00000001` — free sugars vs sugars or carbs, saturated fat vs fat, oily fish vs fish, or ultra-processed kcal vs kcal.

Only recorded days with food, complete values for all five measures and complete positive daily energy qualify. Estimates count. Fasting, incomplete, unlogged, unresolved and insufficiently measured days leave gaps. With no qualifying days, there is no score. Meal review lists editable entries with missing inputs. Zero-calorie foods need only saturated grams for that check. Health imports are read-only.

### Periods and comparisons

[The chart](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/QualityScreen.swift#L185) covers 7, 28, 90 or 365 calendar days through today so far. The Score averages qualifying daily scores equally. Two days scoring 100 and 80 plus five gaps give 90. Change is the rounded difference between unrounded means for this and the preceding equal period, if both exist. Scores round to whole points, using `<1`, `<20` or `<100` near endpoints.

For each measure, [average loss](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/DietQuality.swift#L118) is the sum of `20 − points` divided by **all scored days**. The largest positive loss is highlighted, breaking ties in table order. Tap it for days earning under 20. Select a chart point for one day’s breakdown. Meal percentages use that meal’s calories. Daily percentages and caps use all meals.

### Other readings

Each daily average uses recorded days with that reading, even if another missing measure prevented scoring. Partial amounts round down (≥) and can already exceed a maximum. Missing readings show a dash. Energy shares use `sum(daily % × daily kcal) / sum(daily kcal)` over days with that share. Saturated fat in grams equals its percentage × mean kcal ÷ 900.

These [additional references](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/DietQuality.swift#L26) earn no extra points.

| Frequency | What the app shows |
| --- | --- |
| Daily minimums | Dry whole grains 90 g, nuts 20 g (label 20–30 g), calcium 700 mg, potassium 3,500 mg, vitamin D 10 µg, B12 1.5 µg |
| Daily maximums | Juice and smoothies 150 ml, caffeine 400 mg (healthy, non-pregnant adults only) |
| Two daily thresholds | Iron 8.7 and 14.8 mg, magnesium 270 and 300 mg. Below the first is “Below”, from the first to below the second is “Depends”, then “Met”. |
| Weekly | Cooked fish ≥ 280 g including ≥ 140 g oily fish. Cooked red meat ≤ 500 g including processed red meat. Alcohol ≤ 14 UK units (10 ml pure ethanol each). This limit does not establish a safe intake. |
| “Limit” above zero | Sugar-sweetened drinks per day and processed meat, including poultry, per week |
| Context only | Cooked pulses, ultra-processed energy (`100 × identified NOVA 4 kcal / total kcal`) and plant variety |

Weekly amounts equal `sum(known amounts) / max(1, calendar days / 7)`. Missing days make weekly totals partial. Plant variety averages distinct [plant names](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Analyzer.swift#L303) per week, using separate weeks for 7 and 28 days and every rolling seven-day window for 90 and 365 days. An empty list means zero plants. A missing list means unknown.

For the general references linked in the app, see [the NHS Eatwell Guide](https://www.nhs.uk/live-well/eat-well/food-guidelines-and-food-labels/the-eatwell-guide/), [vitamins and minerals](https://www.nhs.uk/conditions/vitamins-and-minerals/), [WHO on diet](https://www.who.int/news-room/fact-sheets/detail/healthy-diet), [the Nordic recommendations](https://pub.norden.org/nord2023-003/recommendations.html) and [EFSA on caffeine](https://www.efsa.europa.eu/en/topics/topic/caffeine). The points, shortcuts for missing data and presentation are Ainsi’s own design.

## Weight trends and weekly reviews

Ainsi runs these calculations on your device. They use calendar days, kilograms and kcal per day. The limits below describe where the software will produce an estimate. They do not establish what is safe or appropriate for you.

### Which weight counts?

[The diary](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Diary.swift#L445) uses one weight per day. With [Apple Health weight imports](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/HealthModels.swift#L297) enabled, Ainsi selects the latest imported reading for a day. A newer synced revision can replace it. A local entry takes precedence unless the selected Health sample carries a sync ID.

The [reference weight](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Coach.swift#L119) is the mean of available daily weights from 35 to 350 kg over today and the previous six days, rounded to 0.01 kg. One reading is enough. Missing days carry no weight in the mean. A starting weight entered for planning can seed that day's preview without creating a weigh-in.

For a loss goal the reference must be at or below the goal to count as reached. For a gain goal it must be at or above it. This check works even with too little data to estimate expenditure.

### How the diary estimates energy expenditure

1. [Find a window](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Coach.swift#L251) ending at the latest weigh-in, which must be no more than six days old. Use the longest span of 14–28 elapsed days with at least six weigh-in days and no gap over seven days between readings.
2. Require known calories on at least 80% of days **from the first weigh-in day up to, but excluding, the last**. A 14-day span needs at least 12 known days. Average only those known days, accepting 0–20,000 kcal. A day marked as fasting counts as zero. Missing, unresolved or incomplete days are omitted. If a longer span fails these tests, try a shorter one.
3. For every pair of readings at least seven days apart, calculate `(later kg − earlier kg) / days apart`. The median of these slopes is `s` in kg/day. The fitted line has intercept `median(weight − s × day)` and weekly change `7 × s`. With six readings spanning at least 14 days, the app can still show a weight trend without enough food records.
4. Estimate `daily expenditure = mean daily intake − 7,700 × s`. For example, eating 2,300 kcal/day while trending down 0.2 kg/week gives `2,300 − 7,700 × (−0.2 / 7) = 2,520` kcal/day before smoothing. A weekly change larger than 1% of the median weight in either direction blocks this estimate.
5. [Smooth the estimates](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Coach.swift#L228) ending at weigh-ins over the last 28 days up to the latest reading. Keep estimates from 1,500 to 5,000 kcal/day and stop looking back across gaps over seven days between usable estimates. Start with the oldest retained value. For each subsequent estimate, use `a = 1 − 0.5^(days since previous estimate / 7)` and `new = previous + a × (raw − previous)`. After seven days, old and new have equal weight.

Each earlier estimate needs its own window, so Ainsi can look back 62 days. Reopening the app leaves the result unchanged. Correcting older entries can change it. An omitted meal on a day counted as complete can lower the estimate. With sparse records the app can use starting maintenance. An excessive weight trend or an out-of-range expenditure blocks the coach's calorie recommendation. A forecast can still use a valid starting estimate.

### Dates and progress towards a goal

For distance `D = |goal − start|` and pace `p` in kg/week, the [plan duration](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/WeightHistory.swift#L117) is `ceil(7 × D / p)` calendar days, at least one. A fixed date instead requires `p = 7 × remaining kg / days left`. Supported rates are 0.1–0.4 kg/week.

When maintenance `M` is known, [date selection](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/GoalSetup.swift#L15) estimates maintenance at the goal as `E = M + 22 × (goal − start)`. Available room is `E − 1,500` for loss or `5,000 − E` for gain. The maximum pace is `min(0.4, room / 1,100, 0.15 × min(M, E) / 1,100)`. Available whole days run from `ceil(7 × D / maximum pace)` to `floor(7 × D / 0.1)`. If the maximum is below 0.1 or no whole day fits, no date qualifies.

[Schedule status](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/WeightRange.swift#L129) needs three weigh-in days in the latest seven, unless the goal is already reached.

- **Fixed date.** Expected weight follows a straight line from the original starting weight to the goal, using the fraction of planned days elapsed. Within ±0.3 kg counts as on track. Beyond this margin, being further along counts as ahead and less far along as behind. A missed deadline counts as behind.
- **Fixed pace.** Use the median slope over the full recent weight window, even if the food window is shorter. This requires six weigh-in days spanning at least 21 days. Compare weekly change in the intended direction with the requested pace. The on-track margin is `max(0.05, 0.2 × p)` kg/week. Faster is ahead and slower is behind.

### What a weekly review changes

[Review counts](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Diary.swift#L1128) cover the seven completed days before today. Today's weight can already affect the reference and expenditure. The next review falls on the next occurrence of the selected weekday, seven days later if today is that weekday. Each accepted set of targets applies from its effective date until replaced.

[The review](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/PlanReview.swift#L46) recalculates the pace needed for a fixed deadline. It flags expired or infeasible dates. For maintenance or a reached goal the adjustment is zero. Otherwise it subtracts for loss or adds for gain up to `min(7,700 × p / 7, 0.15 × maintenance)`. The result must be within 1,500–5,000 kcal/day. An ordinary review keeps the existing target when the **unrounded** change is under 50 kcal/day, except when the goal is reached. Suggested targets round to the nearest 10 kcal/day.

Manual plans and active temporary adjustments skip routine adaptation. [Automatic changes](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Diary.swift#L1266) require opt-in, a due review, maintenance within the chosen weight range, an existing calorie target, a supported diary estimate and compatible macro targets. A change can be undone that day while the applied targets remain unchanged.

### Maintenance and temporary adjustments

[The maintenance range](App/WeightRange.swift) includes both boundaries. It is the saved centre ±0.5 kg by default, with an adjustable tolerance of 0.1–2 kg. Only seven-day means with at least three weigh-in days qualify. Each mean is rounded to 0.01 kg.

An uninterrupted run of qualifying means above or below the range starts as **Watching**. It becomes **Outside range** once that run includes three actual weigh-in days. Returning within range, crossing to the other side or losing enough readings to calculate a qualifying mean breaks the run. The percentage in range is `round(100 × days within range / qualifying days)`. Fixed periods compare the last N dates through today with the preceding N dates. All time has no comparison period.

You can [defer action for 14 days](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Diary.swift#L1215) for that run. With a usable diary estimate, an existing target and compatible macros, the app can offer a temporary target of **estimated expenditure minus 110 kcal/day** above the range, or **plus 110** below. The result must fit the calorie limits and differ from the current target after rounding to tens. The usual 50 kcal threshold does not apply.

Previous targets return when you end the adjustment, after 14 days, or earlier if the same episode ends, including loss of sufficient data. If you reopen the app late, the original targets resume from the agreed end date.

### Reading Progress

- [Weight](App/WeightHistory.swift) spans 7, 28, 90 or 365 **elapsed** days through today, or all available history. Seven elapsed days have eight endpoints. Each point uses the available seven-day mean, including earlier readings outside the visible period. Dashed segments indicate a missing weigh-in at either end. A missing mean breaks the line.
- **Trend change** is the final mean minus the initial mean. Both must exist at least seven days apart. Weekly change is `change × 7 / elapsed days`. **Measured change** uses the first and last actual readings in view. These figures can differ from the median slope used for expenditure.
- [Nutrition and energy](App/ProgressNutrition.swift) use completed days through yesterday. All time starts at the earliest qualifying intake. Each macro uses the subset of eligible calorie days with complete, non-negative data for that macro. The historical calorie target is weighted by days in effect, including unlogged days. [Goal progress](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/ProgressDetails.swift#L453) compares averages with current targets.
- [Estimated burn](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/Coach.swift#L193) uses records available up to each weigh-in, carrying the resulting estimate forward for up to seven days including that day. A new reading ends the previous estimate even if a replacement cannot be calculated. [Balance](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/ProgressEnergy.swift#L81) is mean intake minus mean expenditure on dates with **both**. Intake bars include all qualifying days. The energy summary prefers matched dates when available.
- Energy charts group dates into 1-day, 1-day, 7-day and 14-day intervals respectively. All time uses `ceil(days / 28)` days per interval. Groups count backwards from yesterday and the oldest absorbs the remainder. Overall means use daily values.

### Why two forecasts can give different dates

[The plan summary](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/WeeklyPlan.swift#L106) uses the selected or recalculated pace when calories match the coach's target. Otherwise it derives a starting pace of `|daily calories − maintenance| × 7 / 7,700`, subject to direction, pace and adjustment limits. [The two scenarios](https://github.com/JustStas/ainsi/blob/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb/App/WeightHistory.swift#L200) start from weight `W` and estimated maintenance `M`.

**Weekly plan.** For signed pace `r` (negative for loss), weight on day `d` follows `W + r × d / 7`, ending exactly at the goal. Every seven days the model updates maintenance to `M + 22 × (planned weight − W)` and adds `7,700 × r / 7` to set daily calories, rounded to tens. A direction mismatch, an adjustment over 15% or a weekly maintenance or target outside the calorie limits prevents a weekly plan date.

**Fixed calories.** Holding daily intake `C` constant uses a separate model with `A = (C − M) / 22` kg and `τ = 9,100 / 22` days. Projected weight is `W + A × (1 − exp(−d / τ))`. This curve gradually approaches `W + A`. A future crossing requires `0 < q = (goal − W) / A < 1` and occurs on day `ceil(−τ × ln(1 − q))`. There is no future date for zero change, the wrong direction or a goal at or beyond the limiting weight.

The fixed scenario normally shows 84 days, extending to the crossing if later. Dates beyond 730 days show as over two years. If `|C − M| × 7 / 9,100` exceeds 1% of starting weight, only seven days are shown without a date. The scenario is unavailable if its endpoint falls outside 35–350 kg.

**Example.** Starting at 77 kg with a goal of 75 kg and estimated maintenance of 2,800 kcal/day, losing 0.2 kg/week would take **70 days** with weekly adjustments. Holding the initial 2,580 kcal/day constant gives `A = −10` and `q = 0.2`, so the model crosses 75 kg on **day 93**. Viewing this comparison leaves the weekly plan date unchanged. Both dates depend on the assumptions of their respective models.

## Checking the implementation

Reviewed on 18 December 2026 against the [calculation and request code](https://github.com/JustStas/ainsi/tree/9a236005dadbbf14fd3a035d0dfdcc2309b7fabb). Links to specific lines refer to that snapshot. The [test suite](Tests) includes worked examples and edge cases. Features and available models can vary by build and account. The copy bundled with the app describes that build. This page can change as the app evolves.
