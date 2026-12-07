import AppKit
import BitKit

/// What a page is when it leaves bit: Share (toolbar, File, sidebar), Copy
/// Link, and a drag to Finder or Mail. A page is a Markdown file;
/// a shared page also has its link.
enum PageShare {
    /// For the share menu: the `.md` file, then the share link when the page has one.
    static func items(_ id: String) -> [Any] {
        var items: [Any] = []
        if let file = Export.markdownFile(id) { items.append(file) }
        if let slug = ShareSetting(App.store.page(id)?.share)?.slug, let url = ShareService.url(slug) { items.append(url) }
        return items
    }

    /// `[[Title|p:id]]` on the pasteboard: pasted into any bit page, it is a link.
    static func copyLink(_ page: PageSummary) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PageLink.markdown(id: page.id, title: page.displayTitle), forType: .string)
    }

    /// The sidebar's Share submenu (the system's services for these items).
    static func menuItem(_ id: String) -> NSMenuItem {
        let picker = NSSharingServicePicker(items: items(id))
        let item = picker.standardShareMenuItem
        item.title = "Share"
        return item
    }
}
