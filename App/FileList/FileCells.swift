import AppKit
import LinceCore

/// Name column cell: icon, editable name, iCloud status badge.
final class NameCellView: NSTableCellView {
    let icon = NSImageView()
    let name = NSTextField(labelWithString: "")
    let badge = NSImageView()
    private var representedPath: String?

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
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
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

    func configure(_ item: FileItem, showExtension: Bool, cloud: CloudStatus?) {
        representedPath = item.url.path
        icon.contentTintColor = nil
        name.stringValue = showExtension ? item.name : item.displayName
        name.toolTip = item.name
        alphaValue = item.isHidden ? 0.5 : 1
        let path = item.url.path
        icon.image = IconCache.shared.icon(for: item) { [weak self] image in
            guard self?.representedPath == path else { return }
            self?.icon.image = image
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

    /// The ".." row: a folder icon and two dots, opening the enclosing folder.
    func configureParent(_ parent: URL?) {
        representedPath = nil
        name.stringValue = ".."
        name.toolTip = parent.map { "Enclosing folder: \($0.path)" }
        name.isEditable = false
        alphaValue = 1
        icon.image = NSImage(systemSymbolName: "arrow.turn.left.up", accessibilityDescription: "Enclosing folder")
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

    func configure(_ text: String, alignment: NSTextAlignment, italic: Bool = false, hidden: Bool = false) {
        label.stringValue = text
        label.alignment = alignment
        label.font = italic ? NSFontManager.shared.convert(.systemFont(ofSize: NSFont.systemFontSize), toHaveTrait: .italicFontMask)
            : .systemFont(ofSize: NSFont.systemFontSize)
        alphaValue = hidden ? 0.5 : 1
    }
}
