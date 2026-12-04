import SwiftUI

/// Third-party software included in Lince, with each license's full text. Distributing the app
/// requires shipping these notices (Apache 2.0 §4, MIT, BSD-3-Clause, SIL OFL, GUST).
/// The texts live in App/Acknowledgements, copied verbatim from the packages.
struct Acknowledgement: Identifiable, Hashable {
    let name: String
    let license: String
    let copyright: String
    let usedFor: String
    let url: URL
    /// Resource name (without .txt) in App/Acknowledgements.
    let file: String

    var id: String { name }

    var text: String {
        guard let url = Bundle.main.url(forResource: file, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "License text missing from this build."
        }
        return text
    }

    static let all: [Acknowledgement] = [
        Acknowledgement(
            name: "swift-markdown-engine", license: "Apache License 2.0",
            copyright: "Copyright 2026 Luca Chen",
            usedFor: "Markdown preview",
            url: URL(string: "https://github.com/nodes-app/swift-markdown-engine")!,
            file: "swift-markdown-engine"),
        Acknowledgement(
            name: "highlight.js", license: "BSD 3-Clause License",
            copyright: "Copyright (c) 2006–2025 Josh Goebel and other contributors",
            usedFor: "Syntax highlighting of code blocks in the Markdown preview",
            url: URL(string: "https://highlightjs.org")!,
            file: "highlight-js"),
        Acknowledgement(
            name: "SwiftMath", license: "MIT License",
            copyright: "Copyright (c) 2023 Computer Inspirations",
            usedFor: "LaTeX formulas in the Markdown preview",
            url: URL(string: "https://github.com/mgriebling/SwiftMath")!,
            file: "SwiftMath"),
        Acknowledgement(
            name: "iosMath", license: "MIT License",
            copyright: "Copyright (c) 2013 MathChat",
            usedFor: "Math typesetting code included in SwiftMath",
            url: URL(string: "https://github.com/kostub/iosMath")!,
            file: "iosMath"),
        Acknowledgement(
            name: "Math fonts (OFL)", license: "SIL Open Font License 1.1",
            copyright: """
                XITS Math: Copyright (c) 2001–2011 the STI Pub Companies; Khaled Hosny
                Asana Math: Copyright (c) 2007–2019 Apostolos Syropoulos
                Euler Math: Copyright (c) 1997, 2009 American Mathematical Society
                Fira Math: Copyright (c) 2018–2020 Xiangdong Zeng
                Garamond Math: Copyright (c) 2018–2022 Yuansheng Zhao and Xiangdong Zeng
                KpMath Light, KpMath Sans: Copyright (c) 2007–2018 Christophe Caignaert
                Lete Sans Math: Copyright (c) 2024 Chenjing Bu, Daniel Flipo
                Libertinus Math: Copyright (c) 2012–2024 The Libertinus Project Authors
                Noto Sans Math: Copyright 2022 Google LLC
                """,
            usedFor: "Fonts for LaTeX formulas, bundled with SwiftMath",
            url: URL(string: "https://openfontlicense.org")!,
            file: "OFL"),
        Acknowledgement(
            name: "Math fonts (GUST)", license: "GUST Font License",
            copyright: """
                Latin Modern Math, TeX Gyre Termes Math: Copyright 2012–2014 \
                B. Jackowski, P. Strzelczyk and P. Pianowski (GUST e-foundry)
                """,
            usedFor: "Fonts for LaTeX formulas, bundled with SwiftMath",
            url: URL(string: "https://www.gust.org.pl/projects/e-foundry")!,
            file: "GUST-Font-License"),
    ]
}

struct AcknowledgementsView: View {
    @State private var selection: Acknowledgement.ID? = Acknowledgement.all.first?.id

    private var selected: Acknowledgement? { Acknowledgement.all.first { $0.id == selection } }

    var body: some View {
        NavigationSplitView {
            List(Acknowledgement.all, selection: $selection) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                    Text(item.license).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            if let item = selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(item.name).font(.title2.bold())
                        Text(item.usedFor).foregroundStyle(.secondary)
                        Text(item.copyright).font(.callout)
                        Link(item.url.absoluteString, destination: item.url).font(.callout)
                        Divider()
                        Text(item.text)
                            .font(.system(.callout, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .textSelection(.enabled)
                    .padding(20)
                }
            }
        }
        .navigationTitle("Acknowledgements")
        .frame(minWidth: 760, minHeight: 480)
    }
}
