# Ainsi Privacy Policy

**17 December 2026** · [Contact Stanislav Nosulenko](mailto:ainsi-support@shtab.uk), the independent developer of Ainsi in the United Kingdom.

You can log food, water and weight without signing in. I don’t run a server that receives your diary, photos or ChatGPT requests. I can’t open your private iCloud or Apple Health records. Ainsi has no ads or tracking tools.

## Where is my diary?

**On your iPhone.** Ainsi uses your entries and goals to show daily totals, trends and weekly reviews. Widgets use a local copy of recent figures such as calories and average weight. Draft photos stay on this device until you log or discard the draft. If you use AI analysis, a copy of the selected images goes to OpenAI.

**On your paired Apple Watch.** If you install Ainsi on your watch, your iPhone sends it a summary of today’s nutrition, fluids, goals and recent weight averages. These can include figures from Apple Health. The watch app and its widgets share the latest summary in the watch’s local Keychain. This transfer excludes meal names, photos and account details. Numbers may be visible on your watch face.

**In iCloud.** When available, [iCloud](https://www.apple.com/legal/privacy/data/en/apple-account/) automatically syncs meals, drinks, manually entered weights, goals, reviews, day labels, favourites, saved products, draft text, analysis results and your preferred country to your private CloudKit database. Weekly reviews can include dated weight readings and nutrition summaries derived from Apple Health. Ainsi leaves photos and sign-in credentials out of this sync.

**In Apple Health, if you connect it.** In **Settings → Apple Health**, choose what to import and share. Import can read all available history for weight, calories, protein, fat, carbohydrates and fibre. Sharing can include existing entries. With **Share via Health**, other authorised apps can also read meal names, portions and diet quality, plus day labels if enabled. Manage permissions in [Apple Health](https://www.apple.com/legal/privacy/data/en/health-app/).

## What goes to OpenAI?

**Sign-in is optional.** Your iPhone connects directly to OpenAI. Ainsi stores sign-in tokens, account and registration identifiers, an installation identifier and your email address, if provided, in this iPhone’s Keychain. Switching ChatGPT accounts keeps the same diary. AI requests use your ChatGPT allowance or eligible credits.

- **Analysis and corrections.** To estimate nutrition, Ainsi sends your description, selected photos, saved instructions and any restaurant, city, country and website details you provide. A correction can include the selected food record, its identifier, ingredients, nutrition, notes, source link, previous comments and summary. These details may reveal information about your health. Crop private details from receipts before adding photos.
- **Search.** Depending on **Settings → Model & instructions**, analysis can use [web search](https://help.openai.com/en/articles/9237897-chatgpt-search). Turning search off still sends the analysis request to OpenAI.
- **Missing nutrients.** When you request an estimate or enable automatic filling after scans, Ainsi sends the product name, ingredients, serving and nutrition. Turn automatic filling off in **Settings → Barcode scans**.
- **Model settings and connection tests.** Ainsi can request a list of available models. **Test connection** sends a fixed prompt asking for “OK”, without your diary, photos or saved instructions.

**Your choice.** In versions with **Analysis permissions** under **Settings → ChatGPT**, you can decline before the first upload and keep logging manually. Allowing analysis covers future requests. The app records your decision and its date locally. Turn off **Send meal details to OpenAI** to stop new uploads and disable automatic filling. Permission to finish analyses in the background is separate and off by default. Without it, Ainsi cancels the request on your phone when you leave the app. OpenAI may already have received it.

In older versions, a request you start can continue after you leave the app. To stop future AI requests, disable automatic filling and sign out.

In **Settings → ChatGPT**, **Sign out** clears the selected account’s tokens and attempts to revoke that session. Account identifiers and email stay on this iPhone to recognise the account later. Other saved accounts are separate. You can also [disconnect Ainsi in ChatGPT](https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites). Signing out does not erase requests already received by [OpenAI](https://openai.com/policies/privacy-policy/).

## What else leaves my phone?

- Looking up a barcode sends the code to [Open Food Facts](https://world.openfoodfacts.org/privacy). With your permission, [Apple Maps](https://www.apple.com/legal/privacy/data/en/apple-maps/) uses your location to find nearby restaurants.
- **Share food** creates a readable `.ainsifood` file with the food name, portion, nutrition and any ingredients, notes, restaurant and source link. It omits photos, diary date, other entries and account details. Check the file and choose a recipient in the iOS share sheet.
- **Share diagnostics** lets you choose who receives a technical report. The local cache keeps up to 20 recent analysis and connection attempts, replacing older ones. It contains app and iOS versions, timing, model names, operation, stage, outcome, background activity and error codes. It excludes photos, meal content, instructions, model replies and credentials. Ainsi does not automatically upload or sync this report.

## What can the developer see?

During beta testing, [TestFlight](https://www.apple.com/legal/privacy/data/en/test-flight/) automatically shares crash logs, usage and device information with me. For email invitations I can see the invitation address and any name entered. For public-link invitations alone Apple hides your name and email. I can see feedback and screenshots you submit. Apple keeps beta feedback for one year and may keep usage and crash data until bugs are resolved.

I use reports and messages to answer questions and fix problems. I keep my copies only as long as needed to investigate, respond and check the fix. Please remove private and health details before sending anything. Posts in the [Telegram](https://telegram.org/privacy) group are visible to other members.

## How do I delete data or withdraw permission?

Delete entries and drafts in Ainsi. Reviews may retain past measurements. Disconnecting Health stops future exchange but may leave earlier imports. Removing the app can leave data in iCloud, Apple Health and Keychain. Manage iCloud storage and Health records separately in iOS. Changes to permissions apply going forward. Services you connect and recipients you choose control their own copies.

## Your rights and contact

I’m responsible for personal information I handle for beta testing and support. My legal basis for handling ordinary technical reports and correspondence is my legitimate interest in fixing problems and responding to users. For optional analysis and Health features I rely on your consent, including explicit consent where required for information about your health.

The services you use may process data outside your country, including in the United States. See [Apple’s privacy policy](https://www.apple.com/legal/privacy/en-ww/) and [OpenAI’s privacy policy](https://openai.com/policies/privacy-policy/) for details about international transfers, safeguards and retention.

Email [ainsi-support@shtab.uk](mailto:ainsi-support@shtab.uk) to ask about your data, exercise your rights or make a complaint. Depending on where you live, you can request access, correction, deletion, restriction or a portable copy, object to processing, or withdraw consent. You can also complain to the [UK Information Commissioner’s Office](https://ico.org.uk/make-a-complaint/) or your local data protection authority.
