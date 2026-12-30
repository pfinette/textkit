# TextKit

The text editor shared by nv, Threads, Satz, Briefing, Dodo and Emailer. An `NSTextView` on Apple's TextKit 1, with what those apps used to copy from each other. It needs macOS 15 or later.

- **`PlainTextView`**: plain-text setup, a key handler, link lookup, height for a given width, and a blue caret that fits the letters instead of the line.
- **`MarkdownTextView`**: adds Return and Tab on lists and quotes, bold, italic and link commands, and ⌘-click on web and mail links.
- **`CleanMarkdown`** hides paired inline marks until the caret enters a span. `__` stays visible, since names such as `__init__` use it. Call `enableCleanMarkdown()` on a Markdown view and use `MarkdownStyler` as both the storage and layout delegate. Custom stylers can call `styleInline` and forward glyph generation to `InlineLink.render`.
- **`InlineLink`** keeps destinations in the file and shows a link editor on click or ⌘K when `presentsLinks` is true.
- **`MarkdownStyler`**: styles Markdown in place for a writing column. nv and Threads use it. The other apps bring their own styler.
- **`ListEdit`** and **`Edit`**: the list logic as plain functions.
- **`NSScrollView(around:)`**: a clear scroll view with a quiet scroll bar.

Create a view with `usingTextLayoutManager: false`, then call `setUp(font:scrolls:)`.

`swift test` runs the tests. Apps pin an exact version. A release is a tag with the date and no leading zeros, such as `2026.1.5`, because SwiftPM wants SemVer. For a second release on one day, apps pin its commit with `revision:`.
