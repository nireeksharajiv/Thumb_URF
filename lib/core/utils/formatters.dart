/// Shared date, time and duration formatting used across the app.
///
/// All functions are pure and locale-independent so that the same session
/// is labelled identically on Home, Sessions, Analytics and Recommendations.
library;

String _two(int n) => n.toString().padLeft(2, '0');

/// `dd/MM/yyyy`, e.g. `10/09/2026`.
String formatDate(DateTime dt) => '${_two(dt.day)}/${_two(dt.month)}/${dt.year}';

/// `HH:mm`, e.g. `09:05`.
String formatTime(DateTime dt) => '${_two(dt.hour)}:${_two(dt.minute)}';

/// `dd/MM HH:mm`, e.g. `10/09 09:05` (compact form for selectors).
String formatShortDateTime(DateTime dt) =>
    '${_two(dt.day)}/${_two(dt.month)} ${formatTime(dt)}';

/// `dd/MM/yyyy HH:mm:ss`, e.g. `10/09/2026 09:05:30`.
String formatFullDateTime(DateTime dt) =>
    '${formatDate(dt)} ${formatTime(dt)}:${_two(dt.second)}';

/// Stopwatch style `mm:ss` (minutes are not wrapped at 60).
String formatClock(Duration d) =>
    '${_two(d.inMinutes)}:${_two(d.inSeconds % 60)}';

/// Compact human form, e.g. `5m 3s`.
String formatDurationShort(Duration d) => '${d.inMinutes}m ${d.inSeconds % 60}s';
