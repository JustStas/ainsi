# Ainsi

Ainsi is a food and weight diary for iPhone, built with SwiftUI. Version **0.1** runs on iOS 17 and later. The interface is in English.

You can log meals, water and weight manually while offline. The app shows your weight history, daily targets, and diet quality. It also includes a Lock Screen widget.

Tap **Add → Water** for a glass or bottle, or enter any amount in mL. Each quick entry has its own row in Diary. Tap a row to change the volume, or swipe left to delete it. Tap **Fluids** in Overview or Diary to see totals or set an optional daily goal on this device. Quick water entries leave the food log and fasting status unchanged.

**Fluids** includes plain **Water**. A 250 mL glass of water adds 250 mL to both readings. A 200 mL tea adds only to Fluids. Review drink estimates in **More nutrients** before saving. Soup, sauces and moisture in food do not count. Older meals have no drink totals until you enter them. Update all devices before syncing quick water entries through iCloud.

When you open Ainsi after 04:00 local time, it may ask you to review yesterday if the calories logged were below half the average for the seven days before it. The average uses days with known calorie totals, including fasting days at 0 kcal. You can confirm the diary is complete or mark yesterday as incomplete or fasting. In Overview, the menu beside the calorie total lets you change the selected day’s status.

Tap **Protein**, **Fat**, **Carbs** or **Fibre** in Overview to see how much each meal contributed on the selected day. In Diet quality, tap a nutrient to see meals with a positive amount, grouped by date with the latest day first.

Open **More nutrients** in a meal to review or edit its nutrition. Overview and Diet quality use the same saved values, including for older meals. Entered and published amounts take priority over estimates. A ≥ sign marks a partial total. When only free sugars are available, they provide a lower bound for total sugars.

In **Settings → Theme**, choose from seven pairs of backgrounds and select **System**, **Light**, or **Dark**. By default, Ainsi follows your iOS appearance and uses Linen in light mode and Charcoal in dark mode. The accent colors and app icon change together with the selected style (Classic, Garden, Coast, or Bloom). Tap the checkmark to apply your selection. Going back without confirming discards the preview.

## Getting started

1. Open `Ainsi.xcodeproj` in Xcode.
2. Select the **Ainsi** scheme and an iPhone simulator, then press **⌘R**.
3. On the **Choose your theme** screen, pick a theme or keep the default, then tap **Continue**. On the next screen, you can connect ChatGPT and Apple Health or tap **Open diary** to get started. Manual logging works without an account, an API key, or a separate server.

To run Ainsi on your own iPhone, select your development team under **Signing & Capabilities** and set unique bundle identifiers for the app and widget. Configure a shared App Group for both targets and update its identifier in [AinsiDaySnapshot.swift](App/AinsiDaySnapshot.swift). To enable iCloud sync, configure your own CloudKit container and set its identifier in [CloudTransport.swift](App/CloudTransport.swift).

## Data and integrations

Read the [Ainsi Privacy Policy](PRIVACY.md).

- The diary is stored on your device. iCloud sync uses a private CloudKit database. Photos are excluded from iCloud sync.
- You can enable Apple Health integration in Settings. Reading and writing Health data require separate permissions.
- Meal analysis sends the description and any selected photos to OpenAI. It requires a ChatGPT sign-in and counts toward your account’s usage limits. Review the estimates before saving.
- In **Settings → Food analysis → Model settings**, Automatic prefers GPT‑6.1 Terra when your account offers it. You can select an available photo-capable model, set its reasoning effort and choose when to use web search. Additional instructions are stored on this device and sent with meal analyses and corrections. Notes for the current meal take priority.
- The barcode scanner looks up products in [Open Food Facts](https://world.openfoodfacts.org/). Contributors provide the data under the [Open Database License (ODbL)](https://world.openfoodfacts.org/terms-of-use). If you connect ChatGPT, Ainsi can send product descriptions and ingredients to OpenAI to estimate missing nutrition values.

## Tests

Select a simulator in Xcode and press **⌘U**. Unit tests are in [Tests](Tests), and UI tests are in [UITests](UITests). To check layouts at different text sizes, run `bash Scripts/check-layout.sh <UDID>` on a dedicated simulator.

## License

The app’s source code is available under the [MIT License](LICENSE).

Invertocat is the GitHub logo and is used to link to the repository under the [GitHub logo guidelines](https://brand.github.com/foundations/logo).
