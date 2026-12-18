# Ainsi

Ainsi is a food and weight diary for iPhone, built with SwiftUI. Version **0.1** runs on iOS 17 and later. The interface is in English.

On first use, read the Privacy Policy and [How Ainsi calculates](CALCULATIONS.md) offline or on GitHub. Confirm both notices before using the diary. This applies to existing installations once per notice version. Sending meal details to OpenAI requires separate permission.

Choose **Calculate my targets** to estimate calories on the phone, **I know my targets** for fixed numbers, or **Just log food** for a diary without targets. By default the calculator starts with maintaining your current weight. You choose any change in weight and pace. Review the estimate before starting your plan. Connections, appearance and a three-step tour are optional. Replay the tour in **Settings → Quick tour**.

You can log meals, water and weight manually while offline. The app shows your weight history, daily targets, and diet quality. Home Screen and Lock Screen widgets show the current day.

**Today** puts the selected day’s calories, macros and fluids above your food log. The pinned summary folds as you scroll the log. Tap its chevron to fold or expand it manually. **Progress** compares your weight trend, energy balance and daily averages with your plan. **Score** shows diet quality and daily nutrient averages. Tap the score ring to inspect a day on the chart. Progress and Score each remember their own period while you switch tabs.

In **Progress**, choose **7D**, **4W**, **3M**, **1Y** or **All**. Tap or drag along either chart to inspect a date. Tap the weight to review or edit a measurement and the goal row to edit your plan. **Forecast** shows the weekly plan when one is available. Select a **Weight changes** row to jump to that range. You can move this card above **Energy balance** in **Settings → Progress layout**.

The bars in **Energy balance** show food intake through yesterday. The blue line shows estimated expenditure and the dashed line follows calorie targets as they changed. When expenditure is available, the three figures compare days with both intake and an estimate. Tap the info button for coverage. **Goal progress** compares average daily intake with today's targets. Tap a nutrient for averages across all periods. **Week summary** covers the last seven completed days.

Open **Progress → Weight** and tap your goal. Choose a date or a weekly pace for weight loss or gain, set a maintenance range, or enter your own targets. **Preview plan** shows calories, macros and the review schedule before you save. **Advanced** opens the detailed editor.

Open **Progress → Goal progress → Weekly review** to see the proposed changes, their effect on calories and macros, and the log entries behind the estimate. Changes under 50 kcal/day leave your calorie target alone. A saved deadline stays fixed until you edit it. Manual targets stay fixed too.

**Maintain** starts with a range of ±0.5 kg around your chosen weight. The app uses a seven-day average with weigh-ins on at least three days. If that average stays beyond the same limit on three weigh-in days, **Today** offers a temporary adjustment or a 14-day pause. Automatic weekly updates are optional and only apply within range when an estimate is available. You can undo an automatic change on the day it happens.

Tap **Log weight** beside your calories in **Today**. The button stays visible in the expanded summary until you record a weight for today or one arrives from Apple Health. Use **+ → Weight** at any time to log a weight for another day or review a saved measurement.

Tap **+ → Food** to describe a meal, use the camera, choose photos, scan a barcode or enter nutrition manually. Tap the date at the top to choose another day. In **Recent** and **Favorites**, scroll through the full list or tap the magnifying glass to search. Tap the checklist next to it to select several foods.

To log one food, tap **+** beside it to use the saved portion or tap the food to change the portion first. Use **Undo** to reverse a quick addition.

After analysis, review each food’s quantity, weight, calories, protein, fat, carbs and fibre. A weight marked **≈** is estimated. Tap the card or **Details** to change the quantity or weight. Both fields describe the same portion. **Nutrition** lets you edit values for that portion, and **Portion options** lets you change the reference weight or volume. Tap **Edit with AI** to describe a correction directly from the card. Check the updated values before saving.

Open a food in **Today → Food log** and tap **Share food** (the square with an up arrow) to send one `.ainsifood` file. It includes the portion shown in the editor, nutrition, ingredients, notes, restaurant and source when available. Open a received file in Ainsi, check the quantity and date, then tap **Add to diary**. Expand **Portion options** to change units or serving size. Closing the review leaves your diary unchanged. Both people need a version of Ainsi that supports food files.

During analysis the model chooses an icon for the whole food or drink. If it chooses `other`, Ainsi shows a fork and knife. Entries without a saved choice, including older and manually entered foods, can still use an offline name match.

Food icons use the colors of the macro goals in Today. The color shows which daily goal the portion contributes the largest percentage to. Plain water is blue. Other icons are coffee brown if all the portion’s macros round to zero grams or no positive contribution can be compared with a known goal. A long food name is shortened in lists. Open the entry to see and edit the original name.

In **+ → Food → Barcode**, tap the flashlight in the top-right corner of the camera preview to light up a code. The light turns off when scanning stops, including when you type the code instead.

In **Today**, swipe right on the **Food log** heading or the space around entries to open the previous day. Swipe left to move forward one day, up to today. The date strip and log move together, whether you drag the dates or the log. Swipe directly on an entry to use its row actions.

**Food log** shows the newest entries first for each day. Tap the arrows beside the entry count to switch to **Oldest first** or sort by **Calories**, **Protein**, **Fat**, **Carbs** or **Fibre**. Each row shows the selected amount for the portion you ate, highest first. Foods with unknown amounts and water entries follow. Your choice applies to all days on this device.

Tap **+ → Water** for a glass or bottle, or enter any amount in mL. When sorting by time, food and water appear together. Changing a portion or volume keeps the original logging time. Tap a row to change the volume, or swipe left to delete it. Tap **Fluids** in Today to see totals or set an optional daily goal on this device. Quick water entries leave the food log and fasting status unchanged. You can change the date before saving. Selecting a day on the Score chart sets the date for **+ → Weight**, **+ → Food** and **+ → Water**.

**Fluids** includes plain **Water**. A 250 mL glass of water adds 250 mL to both readings. A 200 mL tea adds only to Fluids. In manual entry, enter the serving volume and select **Count towards fluids** to count it towards Fluids. A zero-calorie entry explicitly marked as plain water also preserves fasting and imported nutrition totals. Review drink estimates in **More nutrients** before saving. Soup, sauces and moisture in food do not count. Older meals have no drink totals until you enter them. Update all devices before syncing quick water entries through iCloud.

When you open Ainsi after 04:00 local time, it may ask you to review yesterday if the calories logged were below half the average for the seven days before it. The average uses days with known calorie totals, including fasting days at 0 kcal. You can open yesterday, answer later, or mark the day as incomplete or fasting. Only days with food entries can be confirmed as complete. In Today, the three dots beside **Food log** let you change the selected day’s status.

Tap **Protein**, **Fat**, **Carbs** or **Fibre** in Today to see your target and how much you have left or have gone over. Tap the expanded tile again to close it, or tap its arrow to see how much each meal contributed on the selected day. In Score, tap a nutrient to review meals grouped by date. A day below target remains available for review even when every contribution was zero.

Open **More nutrients** in a meal to review or edit its nutrition. Enter all values for the selected quantity. If you choose half a serving first, enter the calories and nutrients for that half. Today and Score use the same saved values, including for older meals. Entered and published amounts take priority over estimates. A ≥ sign marks a partial total. When only free sugars are available, they provide a lower bound for total sugars.

In **Settings → Preferred country**, choose the region used for new meals. Saved drafts retain their own country.

In **Settings → Appearance**, choose from seven pairs of backgrounds and select **System**, **Light**, or **Dark**. By default, Ainsi follows your iOS appearance and uses Linen in light mode and Charcoal in dark mode. The accent colors and app icon change together with the selected style (Classic, Garden, Coast, or Bloom). Tap the checkmark to apply your selection. Going back without confirming discards the preview.

## Home Screen widgets

Open Ainsi once after installing or updating. Touch and hold the Home Screen, choose **Edit → Add Widget** and search for **Ainsi**. The widgets follow the appearance saved in **Settings → Appearance**. iOS tinting may change their colours.

| Widget | What you can do |
| --- | --- |
| Today | See calories, protein, fat, carbs and fibre. Choose up to three action buttons. |
| Three dots | Follow your protein, fat and carb targets in three rings. Choose up to three action buttons. |
| Left today | Check your remaining calories, protein and fibre. When a goal is unavailable, you see the logged amount. A ≥ sign marks a partial total. |
| Fluids | See all drinks and the plain water total. Tap **+ 250 mL** to record one glass or tap the background to choose an amount. |
| Weight | See your seven-day average. A maintenance range appears when configured. Tap to view Progress or log a weight if the week is empty. |
| Quick log | Open the camera, barcode scanner, water editor or weight editor for today. |

Touch and hold **Today** or **Three dots** and choose **Edit Widget**. Set **Buttons** to **None**, **One**, **Two** or **Three**, then choose an action for each position. Each copy has its own settings. The default buttons open the camera and barcode scanner. You can also log weight, view progress, or choose one of two water actions. **Add 250 mL of water** records a glass with one tap. **Choose water amount** opens the editor so you can enter a different volume.

Widget actions use today even when the diary is displaying another day. A glass logged by the widget extension is counted immediately in Fluids and transferred to the diary when you next open Ainsi. You can edit or delete it like any other water entry. The Lock Screen still offers **Daily calories** and **Daily macros**.

## Apple Watch

Install **Ainsi** from **Watch → My Watch** on your paired iPhone (watchOS 10 or later). Open Ainsi on the iPhone and watch. The watch shows a read-only summary of today's nutrition, fluids and seven-day average weight. The update time appears below the cards.

Touch and hold a watch face, tap **Edit**, swipe to **Complications** and choose **Ainsi** in a supported space. Turn the Digital Crown to open the Smart Stack, then touch and hold to add a widget. The available choices depend on the space and the face.

- For a wide space, choose **Today**, **Three dots**, **Daily macros**, **Fluids and water**, **Weight trend** or **Left today**.
- For a circle, choose **Calories**, **Protein**, **Fluids**, **Calorie goal**, **Average weight** or **Macro rings**. Calories and Fluids also fit corners. Calories supports an inline space.
- The rings show progress towards each goal. In **Three dots** and **Macro rings**, protein is on top, carbs on the left and fat on the right. The calorie ring fills as you eat. The number shows what is left or how much you went over. Without a goal or with incomplete totals it shows the intake instead.

The phone sends a new summary when the diary changes. watchOS schedules delivery and screen updates, so changes may take time to appear. At midnight the watch hides the previous day’s numbers until the next summary arrives. Open Ainsi on both devices to refresh the data.

## Getting started

1. Open `Ainsi.xcodeproj` in Xcode.
2. Select the **Ainsi** scheme and an iPhone simulator, then press **⌘R**.
3. On the **Choose your theme** screen, pick a theme or keep the default, then tap **Continue**. On the next screen, you can connect ChatGPT and Apple Health or tap **Open diary** to get started. Manual logging works without an account, an API key, or a separate server.

To run Ainsi on your own iPhone, select your development team under **Signing & Capabilities** and set unique bundle identifiers for the app and widget. Configure a shared App Group for both targets and update its identifier in [AinsiDaySnapshot.swift](App/AinsiDaySnapshot.swift). For the two watch targets, set the same signing team, use bundle identifiers prefixed with your iPhone app identifier, and update the companion identifier and the shared [watch keychain group](Watch/Watch.entitlements). To enable iCloud sync, configure your own CloudKit container and set its identifier in [CloudTransport.swift](App/CloudTransport.swift).

## Data and integrations

Read the [Ainsi Privacy Policy](PRIVACY.md).

- The diary is stored on your device. iCloud sync uses a private CloudKit database. **Settings → Sync via iCloud** shows the last successful sync recorded on this device and offers **Sync now**. After a connection problem you can try again when iCloud allows it. Meal photos, account credentials and raw Apple Health imports stay out of diary sync. Synced weekly reviews can include dated weights and nutrition summaries from Apple Health.
- You can enable Apple Health integration in Settings. Reading and writing Health data require separate permissions. The first sync imports all available weight and nutrition history for your selected types. Existing connections backfill automatically on upgrade. Check **Settings → Apple Health → Sync details → Days imported**. If several apps supply nutrition data, choose one source and tap **Save**. Review import and sharing options separately. Saving your Health connection excludes the entire diary from device backups even after you disconnect. Before a new meal replaces an imported daily total in Ainsi or ends a fast, you can review the change and cancel.
- Before sending meal details to OpenAI for the first time, Ainsi asks for permission. Cancel to keep editing without sending. In **Settings → ChatGPT**, you can withdraw permission and separately allow analyses to finish in the background. Background use is off by default. Signing out or switching accounts resets these permissions. Analysis uses your ChatGPT allowance. Review the estimates before saving.
- In **Settings → Model & instructions**, Automatic prefers GPT‑6.1 Terra when your account offers it. You can select an available photo-capable model, set its reasoning effort and choose when to use web search. **Off** disables search for meal analysis and corrections, including restaurant orders. Meals still go to ChatGPT. Additional instructions are stored on this device and sent with meal analyses and corrections. Notes for the current meal take priority.
- The barcode scanner looks up products in [Open Food Facts](https://world.openfoodfacts.org/). Contributors provide the data under the [Open Database License (ODbL)](https://world.openfoodfacts.org/terms-of-use). With ChatGPT connected, you can opt in under **Settings → Barcode scans** to send the product name, ingredients, serving and nutrition to OpenAI after each scan to estimate missing values.

## Interface design

Start with native SwiftUI or UIKit controls and use Apple’s Liquid Glass styles where available. Keep system gestures, animations and accessibility. For example, use a segmented `Picker` for period selection. A custom view makes sense when the system component cannot deliver the intended behavior or appearance, such as a chart that needs drawing options beyond Swift Charts.

## Troubleshooting food analysis

1. Open **Settings → ChatGPT**, sign in and tap **Test connection**. This uses your ChatGPT allowance to ask the selected model for “OK”. Automatic uses the same model selection as photo analysis. Success confirms a completed text reply. Photo uploads, web search and nutrition estimates are outside this check.
2. If analysis fails, tap **Share diagnostics** in the error message or **Settings → Feedback & diagnostics → Share diagnostics**. Choose a private recipient in the iOS share sheet. The JSON file includes technical details for up to 20 recent attempts, including connection checks. It excludes photos, diary entries, prompts, replies and account details. Nothing is sent automatically.

## Tests

Reuse at most two simulator devices. The standard test setup uses an iPhone 17 on iOS 26.2 for the [reference images](Tests/ReferenceImages/iOS26.2) and an iPhone Duo on iOS 27.2 for its two displays. Run one device at a time. Use the viewport tests for other screen sizes and pass `-parallel-testing-enabled NO` to `xcodebuild` to avoid creating test clones.

Find an idle simulator with `xcrun simctl list devices available`. Select it in Xcode and press **⌘U** to run [unit tests](Tests) and [UI tests](UITests). After the last check, including a failed or cancelled run, use `xcrun simctl shutdown "$ID"` and verify `Shutdown` with `xcrun simctl list devices "$ID"`, where `ID` is the selected UDID.

For layout checks at different text sizes, run `bash Scripts/check-layout.sh "$ID"`. This script and the TestFlight build commands shut down their selected simulator automatically after testing. Use a dedicated device for these commands.

## TestFlight releases

The release command targets the **Ainsi Beta** external group. It builds the committed snapshot at `HEAD`, runs `AinsiTests` alongside the archive, checks both signatures and entitlements, and uploads through Xcode. Fastlane’s Spaceship client handles build numbering, What to Test, automatic notifications, Beta App Review and the final check for **Testing** in the group. The command never submits an App Store release.

On a new release Mac, sign in to Xcode, install a compatible Ruby with Bundler (tested with Homebrew Ruby 3.3) and run `make beta-setup`. Store the App Store Connect team key with the App Manager role at `~/.config/ainsi/testflight/AuthKey_<key_id>.p8`. In the same directory, put the following fields in `config.json`. Use strings, keep both files outside Git and restrict access to the owner (`700` on the directory, `600` on each file).

```json
{
  "key_id": "<App Store Connect key ID>",
  "issuer_id": "<issuer UUID>",
  "team_id": "<Apple Developer team ID>",
  "app_id": "<numeric Apple app ID>",
  "group_id": "<external group UUID>"
}
```

| Command | Action |
| --- | --- |
| `make beta-test` | Run the release tests against simulated Apple responses. |
| `make beta-status` | Read the latest build and the next number. Use `BUILD=123` to inspect a specific build. |
| `make beta-dry-run` | Run local tests and verify the signed archive without uploading. Use `SIMULATOR_ID` to select a specific iPhone simulator. |
| `make beta` | Release to external testers and wait for confirmation. Use `NOTES=/path/to/notes.txt` to replace the [default English test plan](Scripts/what-to-test.en-GB.txt). |
| `make beta-bg` | Start the same release in the background and print the log path. |
| `make beta-resume` | Continue the last confirmed upload on this Mac, using its original build number and notes. |

The first upload must complete before a release can resume. If Xcode reports a connection failure during upload, check `make beta-status` before retrying. Repeating `make beta` for the last successfully uploaded commit reuses the recorded build. The command waits up to two hours for processing and review. Use `make beta-resume` if the wait times out. Logs go to `~/Library/Logs/Ainsi/TestFlight`, and uploaded archives go to Xcode Organizer.

## License

The app’s source code is available under the [MIT License](LICENSE).

[Food Icon Pack Classic](https://foodiconpack.com) by Michael Bollin is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Ainsi uses [the original artwork](https://github.com/michaelbollin/food-icons/tree/6ac3ac63cc44fb8ed5b9fa5936a381f214092583/classic) as monochrome templates with its own size, tint and background. Ainsi expanded the set with 27 illustrations created using OpenAI ImageGen and converted to SVG. See [artwork attribution and license](App/FoodIconPack-LICENSE.txt).

Invertocat is the GitHub logo and is used to link to the repository under the [GitHub logo guidelines](https://brand.github.com/foundations/logo).
