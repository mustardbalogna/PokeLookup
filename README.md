# PokeLookup

A native iPhone and iPad app for comparing Pokémon card prices. Open `PokeLookup.xcodeproj` in Xcode 26.2 or later, select the PokeLookup scheme, set your signing team and run on a device with a rear camera. The app target supports iOS 16+. Manual price lookup also works in the simulator.

## Scan a page

1. Tap **Open binder camera**. Keep the page upright, fill the preview and tilt away from glare.
2. **Auto** finds up to 12 rectangles. If sleeves or patterned backgrounds confuse it, align the pockets with **3 × 3**, **2 × 2** or **1 card**. Move closer if the printed numbers are tiny.
3. Hold steady for two matching observations. Each badge names its source and currency. A guide price can appear first and update as PriceCharting or Collectr responds.
4. Tap a pocket to hold the image and inspect its card. **Compare** shows candidate artwork and sets when the match needs confirmation. Use **Correct card or set** for mistakes. Corrections apply to the held page. Tap **Resume** to scan again.
5. Tap **Collectr** or **PriceCharting** under the matched card to open it externally. **Open both** loads the two pages in separate tabs inside PokeLookup. Switch tabs without losing your scroll position or use the arrow to open the selected card externally. Automatic price requests run separately from these buttons.
6. Tap **View eBay listings** or **View sold listings** in card details. Both links open eBay Australia with the card name and printed number filled in. The app makes no background requests to eBay. **Refresh prices** updates the price guides.

**Snapshot** preserves the original single-card save, Photos export and Japanese name lookup. English snapshots also show catalogue suggestions. **Check prices** accepts a name and printed fraction such as `Charizard ex 199/165`. Saved English scans can be checked from their detail screen.

## Currency and price sources

Open **Currency and price sources** on the home screen or tap the sliders in the scanner or card details. Choose **Display currency** and tap **Save**. AUD is the default. There are 23 currencies and an **Original currency** option. Switching currency updates existing prices without rescanning. In card details the original price appears underneath a conversion. External pages keep their own settings.

[Frankfurter](https://frankfurter.dev/) supplies daily reference rates. One USD-based table covers the entire binder. Only currency codes are sent to this service. Rates are refreshed after six hours or with **Refresh exchange rates**. A locally saved table can be used for up to 24 hours after download. If a required rate is missing or the table expires, the original currency is shown. Converted values are estimates.

| Source | Access | What appears |
| --- | --- | --- |
| [TCGdex](https://tcgdex.dev/reference/card) | No key | English catalogue, card art, available TCGplayer finish prices in USD and Cardmarket trends in EUR |
| [eBay Australia](https://www.ebay.com.au/) | No key | Prefilled searches for active and sold listings. No price import or averaging |
| [PriceCharting](https://www.pricecharting.com/api-documentation) | Public card page or optional subscription token | Ungraded USD quote when the card title, number and set match. Saving a token uses the API instead of the page. |
| [Collectr](https://app.getcollectr.com/) | Public machine-readable card page | USD market price when the catalogue supplies one product ID and the page confirms the card name, fraction and set. Otherwise open the link or prefilled search. |

The camera prefers Collectr, then PriceCharting, then the first available TCGdex guide price. The two automatic page lookups can be switched off independently. Reports are reused in memory for five minutes. Each site gets one page request at a time, spaced at least 1.2 seconds apart. The reader skips redirects, access challenges and unverified values. The optional PriceCharting token stays in the device Keychain. Clear the token and turn off the switch to disconnect entirely.

This is a personal build. Check the [Collectr terms](https://www.getcollectr.com/terms-and-conditions) and [PriceCharting terms](https://www.pricecharting.com/page/terms-of-service) before using automatic lookups. The availability of a public page does not establish permission to automate access or redistribute prices.

## Recognition and limits

- Vision and Core Image locate, straighten and read the name and collector-number regions on device. A grid is a fixed crop and requires manual alignment. Tracking keeps duplicate copies separate.
- An English catalogue lookup uses the printed set size and number, including secret rares. When the number is hidden, a local index of TCGdex card names supplies possible prints. The first lookup may download catalogue metadata and reference thumbnails.
- The visual check compares brightness-normalised RGB patterns across the card interior. A strong, distinct match can recover a missing or misread name. A weaker visual match needs agreement on name and number. If reference images are unavailable, a unique name and fraction can still match. Searches with more than 16 candidate images skip automatic image downloads and may require selection.
- A readable name or fraction is needed. Matching has not been calibrated against a real binder. Glare, blur, identical reprints and partial occlusion can cause misses. Finish, authenticity, grading and condition are not detected. Live matching targets English cards with numeric collector fractions. Use Snapshot or manual eBay search for Japanese cards and non-numeric promo identifiers.
- Live frames stay in memory on the device. Only catalogue requests and matched card queries go to the selected services. Saved snapshots are in the app's Documents directory. Photos export is optional.

## Verification

Run Product → Test in Xcode. The test target currently inherits iOS 26.2 from the project. `BinderTests` covers recognition, image similarity, uncertain results, geometry, duplicate tracking, guide parsing, prefilled eBay searches and Collectr links. These tests use local fixtures.

PriceTests covers page identity checks, grade and currency filtering, exchange rates, and fallback order. For a device check, try two identical cards, one secret rare, a glare-covered number and an empty pocket. Check the overlays in portrait and landscape, compare the reference artwork, change pages, hold and resume, deny camera access and return from Settings. Verify the active and sold searches on eBay Australia, check Collectr links with and without product IDs and confirm that an unavailable feed leaves the other prices usable. Switch between AUD, JPY and original currency on a held page and verify the preference survives restarting the app.
