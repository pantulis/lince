import AppKit
import LinceCore

/// How the file list looks, from View Options. Built once per change, shared by every cell.
struct ListStyle {
    var font: NSFont
    var italicFont: NSFont
    var iconSize: CGFloat
    var rowHeight: CGFloat
    var relativeDates: Bool
    var iconPreviews: Bool

    @MainActor
    init(_ prefs: Preferences) {
        font = .systemFont(ofSize: prefs.listTextSize)
        italicFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        iconSize = prefs.listIconSize.points
        rowHeight = ListMetrics.rowHeight(textSize: prefs.listTextSize, iconSize: prefs.listIconSize.points)
        relativeDates = prefs.relativeDates
        iconPreviews = prefs.iconPreviews
    }
}

/// Name column cell: icon, editable name, iCloud status badge.
final class NameCellView: NSTableCellView {
    let icon = NSImageView()
    let name = NSTextField(labelWithString: "")
    let badge = NSImageView()
    private var representedPath: String?
    private var iconWidth: NSLayoutConstraint!
    private var iconHeight: NSLayoutConstraint!

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        name.translatesAutoresizingMaskIntoConstraints = false
        name.lineBreakMode = .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = true
        name.isEditable = false
        name.drawsBackground = false
        name.isBordered = false
        name.font = .systemFont(ofSize: NSFont.systemFontSize)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.contentTintColor = .secondaryLabelColor
        badge.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        addSubview(icon)
        addSubview(name)
        addSubview(badge)
        imageView = icon
        textField = name
        iconWidth = icon.widthAnchor.constraint(equalToConstant: 16)
        iconHeight = icon.heightAnchor.constraint(equalToConstant: 16)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidth,
            iconHeight,
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 4),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 16),
        ])
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func apply(_ style: ListStyle) {
        if iconWidth.constant != style.iconSize {
            iconWidth.constant = style.iconSize
            iconHeight.constant = style.iconSize
        }
        if name.font != style.font { name.font = style.font }
    }

    func configure(_ item: FileItem, showExtension: Bool, cloud: CloudStatus?, style: ListStyle) {
        apply(style)
        representedPath = item.url.path
        icon.contentTintColor = nil
        icon.imageScaling = .scaleProportionallyUpOrDown
        name.stringValue = showExtension ? item.name : item.displayName
        name.toolTip = item.name
        alphaValue = item.isHidden ? 0.5 : 1
        let path = item.url.path
        let update: @MainActor (NSImage) -> Void = { [weak self] image in
            guard self?.representedPath == path else { return }
            self?.icon.image = image
        }
        icon.image = IconCache.shared.icon(for: item, update: update)
        if style.iconPreviews, let thumbnail = IconCache.shared.thumbnail(for: item, pointSize: style.iconSize,
                                                                         scale: window?.backingScaleFactor ?? 2, update: update) {
            icon.image = thumbnail
        }
        switch cloud {
        case .notDownloaded?:
            badge.image = NSImage(systemSymbolName: "icloud.and.arrow.down", accessibilityDescription: "In iCloud, not downloaded")
        case .downloading?:
            badge.image = NSImage(systemSymbolName: "arrow.down.circle.dotted", accessibilityDescription: "Downloading")
        case .uploading?:
            badge.image = NSImage(systemSymbolName: "icloud.and.arrow.up", accessibilityDescription: "Uploading")
        case .error?:
            badge.image = NSImage(systemSymbolName: "exclamationmark.icloud", accessibilityDescription: "Sync error")
        default:
            badge.image = nil
        }
        badge.isHidden = badge.image == nil
    }

    /// The ".." row: a small up arrow and two dots, opening the enclosing folder.
    func configureParent(_ parent: URL?, style: ListStyle) {
        apply(style)
        representedPath = nil
        name.stringValue = ".."
        name.toolTip = parent.map { "Enclosing folder: \($0.path)" }
        name.isEditable = false
        alphaValue = 1
        // At its own size, a bit smaller than the text, rather than stretched to fill the icon box.
        icon.imageScaling = .scaleNone
        icon.image = NSImage(systemSymbolName: "arrow.turn.left.up", accessibilityDescription: "Enclosing folder")?
            .withSymbolConfiguration(.init(pointSize: style.font.pointSize - 3, weight: .medium))
        icon.contentTintColor = .secondaryLabelColor
        badge.image = nil
        badge.isHidden = true
    }
}

/// Plain text cell for secondary columns.
final class TextCellView: NSTableCellView {
    let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ text: String, alignment: NSTextAlignment, style: ListStyle, italic: Bool = false, hidden: Bool = false) {
        label.stringValue = text
        label.alignment = alignment
        let font = italic ? style.italicFont : style.font
        if label.font != font { label.font = font }
        alphaValue = hidden ? 0.5 : 1
    }
}
