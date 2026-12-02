import HashmarkCore
import UIKit

/// The document's headings; choosing one scrolls the page to it.
final class OutlineViewController: UITableViewController {
    var headings: [OutlineHeading] {
        didSet { if isViewLoaded { tableView.reloadData() } }
    }
    var choose: (OutlineHeading) -> Void
    /// The sheet on iPhone has a Done button; the sidebar on iPad doesn't need one.
    private let showsDoneButton: Bool
    private var minimumLevel: Int { headings.map(\.level).min() ?? 1 }

    init(headings: [OutlineHeading], showsDoneButton: Bool = false, choose: @escaping (OutlineHeading) -> Void = { _ in }) {
        self.headings = headings
        self.choose = choose
        self.showsDoneButton = showsDoneButton
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.text("Outline")
        tableView.accessibilityIdentifier = "outline.list"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "heading")
        if showsDoneButton {
            navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { headings.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let heading = headings[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "heading", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = heading.title
        content.textProperties.font = .preferredFont(forTextStyle: heading.level == minimumLevel ? .headline : .body)
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.textProperties.numberOfLines = 0
        content.secondaryText = L10n.format("Heading level %lld", heading.level)
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.adjustsFontForContentSizeCategory = true
        content.secondaryTextProperties.numberOfLines = 0
        content.directionalLayoutMargins.leading = CGFloat(heading.level - minimumLevel) * 16
        cell.contentConfiguration = content
        cell.accessibilityLabel = Self.accessibilityLabel(for: heading)
        cell.accessibilityTraits.insert(.button)
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        choose(headings[indexPath.row])
    }

    /// "Install, heading level 2": VoiceOver says what the indentation shows.
    static func accessibilityLabel(for heading: OutlineHeading) -> String {
        L10n.format("%@, heading level %lld", heading.title, heading.level)
    }
}
