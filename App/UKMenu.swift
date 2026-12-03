import WebKit

@MainActor enum UKMenu {
    struct MissingData: LocalizedError {
        var reason: String
        var errorDescription: String? { reason }
    }

    static func url(_ slug: String) -> URL? {
        let characters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard (1...120).contains(slug.count),
              slug.unicodeScalars.allSatisfy(characters.contains),
              slug.first != "-", slug.last != "-" else { return nil }
        return URL(string: "https://www.mcdonalds.com/gb/en-gb/product/\(slug).html")
    }

    static func parse(name: String, rows: [[String]], url: URL) -> Food? {
        guard let header = rows.first, header.count > 1,
              header[1].lowercased().contains("per portion"),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let nutrients: [String: WritableKeyPath<Food, Double?>] = [
            "energykcal": \.kcal, "fatg": \.fat, "proteing": \.protein,
            "carbohydrateg": \.carbs, "carbohydratesg": \.carbs, "fibreg": \.fiber,
            "ofwhichsaturatedg": \.saturatedFat, "ofwhichsaturatesg": \.saturatedFat,
            "ofwhichsugarg": \.sugars, "ofwhichsugarsg": \.sugars, "saltg": \.sodium
        ]
        var item = Food()
        var seen = Set<WritableKeyPath<Food, Double?>>()
        for row in rows.dropFirst() where row.count >= 2 {
            let label = row[0].lowercased().filter { $0.isLetter || $0.isNumber }
            guard let key = nutrients[label] else { continue }
            guard seen.insert(key).inserted else { return nil }
            let unit = key == \.kcal ? "kcal" : "g"
            var input = row[1].lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if input.hasSuffix(unit) { input.removeLast(unit.count) }
            if let value = Double(input.trimmingCharacters(in: .whitespacesAndNewlines)),
               value.isFinite && (0...10000).contains(value) {
                // UK tables report salt equivalent (g) = sodium (g) × 2.5.
                item[keyPath: key] = key == \.sodium ? value * SaltEquivalent.sodiumMgPerGram : value
            }
        }
        guard item.kcal != nil, seen.contains(\.protein), seen.contains(\.fat), seen.contains(\.carbs) else { return nil }
        item.name = name
        item.sourceURL = url.absoluteString
        item.sourceType = "verified"
        if let pack = name.lowercased().firstMatch(of: #/\bdip\s*[-–]\s*(\d+)\s*(g|ml)\s*$/#),
           let amount = Double(pack.1), (1...1000).contains(amount) {
            if pack.2 == "g" { item.gramsPerServing = amount }
            else { item.millilitresPerServing = amount }
            item.portionWeightEstimated = false
        }
        return item
    }

    static func fetch(slug: String) async throws -> Food {
        guard let page = url(slug) else { throw MissingData(reason: "Invalid product link.") }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        let loader = MenuLoader(page)
        view.navigationDelegate = loader
        defer {
            view.stopLoading()
            view.navigationDelegate = nil
        }
        view.load(URLRequest(url: page))
        let deadline = ContinuousClock.now.advanced(by: .seconds(23))
        repeat {
            try await Task.sleep(for: .milliseconds(350))
            if let error = loader.failure { throw error }
            if let item = loader.food { return item }
            if view.url == page { loader.inspect(view) }
        } while ContinuousClock.now < deadline
        throw MissingData(reason: "The per-serving nutrition table is unavailable. " + loader.details)
    }
}

@MainActor private final class MenuLoader: NSObject, WKNavigationDelegate {
    let page: URL
    var food: Food?
    var failure: Error?
    var details = ""
    private var inspecting = false

    init(_ page: URL) { self.page = page }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard navigationAction.targetFrame?.isMainFrame == true else { return .cancel }
        guard navigationAction.request.url == page else {
            failure = UKMenu.MissingData(reason: "The product address has changed.")
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let response = navigationResponse.response as? HTTPURLResponse
        guard response?.url == page, response?.statusCode == 200 else {
            failure = UKMenu.MissingData(reason: "The McDonald’s website returned code \(response?.statusCode ?? 0).")
            return .cancel
        }
        return .allow
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if failure == nil { failure = error }
    }

    func inspect(_ view: WKWebView) {
        guard !inspecting else { return }
        inspecting = true
        let script = #"""
        (() => {
          const clean = el => {
            if (!el) return "";
            const node = el.cloneNode(true);
            node.querySelectorAll(".sr-only,.visually-hidden").forEach(n => n.remove());
            return node.textContent.trim().replace(/\s+/g," ").slice(0,200);
          };
          const heading = clean(document.querySelector("h1"));
          const table = [...document.querySelectorAll("table")].find(
            t => /per\s+portion/i.test(t.rows[0]?.textContent || ""));
          if (table && !table.dataset.ritmSeen) {
            table.dataset.ritmSeen = "1";
            table.scrollIntoView();
          }
          return {url:location.href, heading, rows: table
            ? Array.from(table.rows).slice(0,40).map(r => Array.from(r.cells).slice(0,2).map(clean))
            : []};
        })()
        """#
        view.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self else { return }
            self.inspecting = false
            guard let data = result as? [String: Any], data["url"] as? String == self.page.absoluteString,
                  let name = data["heading"] as? String, let rows = data["rows"] as? [[String]] else { return }
            self.food = UKMenu.parse(name: name, rows: rows, url: self.page)
            #if DEBUG
            self.details = String("\(name) \(rows)".prefix(650))
            #endif
        }
    }
}
