import 'dart:async';

/// Fetches one page of rows covering the inclusive row range [from]..[to].
typedef CloudPageFetcher =
    Future<List<Map<String, dynamic>>> Function(int from, int to);

/// Inserts (idempotently) one chunk of rows.
typedef CloudChunkWriter = Future<void> Function(List<Map<String, dynamic>> rows);

/// Waits before a retry. Injectable so tests run without real delays.
typedef RetryDelay = Future<void> Function(Duration delay);

/// Raised when cloud readings cannot be transferred completely. Partial data
/// is never returned or reported as complete.
class CloudTransferException implements Exception {
  const CloudTransferException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() =>
      cause == null ? 'CloudTransferException: $message' : 'CloudTransferException: $message ($cause)';
}

/// Implemented by cloud repositories that know which stored sessions are
/// missing readings (an upload that did not finish or failed verification).
abstract interface class CloudIntegrityReporter {
  /// Ids of cloud sessions whose readings are known to be incomplete, as of
  /// the last session listing.
  Set<String> get incompleteSessionIds;
}

/// Pure, backend-agnostic helpers for moving large reading sets to and from
/// the cloud safely:
///
/// - [fetchAllPages] reads every page (Supabase returns at most 1,000 rows
///   per request by default), retries a failed page, removes duplicate rows
///   and fails as a whole rather than returning partial data.
/// - [uploadInChunks] writes rows in chunks, retrying each chunk.
///
/// The Supabase calls themselves are passed in as functions, which keeps
/// this logic testable without a live database.
class CloudReadingsTransfer {
  const CloudReadingsTransfer({
    this.pageSize = 1000,
    this.chunkSize = 250,
    this.maxAttempts = 3,
    this.retryDelay = const Duration(milliseconds: 400),
    this.delay = _defaultDelay,
    this.maxPages = 100000,
  }) : assert(pageSize > 0),
       assert(chunkSize > 0),
       assert(maxAttempts > 0);

  /// Rows requested per page. Matches Supabase's default `max-rows` (1,000).
  final int pageSize;

  /// Rows written per insert request.
  final int chunkSize;

  /// Attempts per page or chunk before the whole transfer fails.
  final int maxAttempts;

  /// Base delay before a retry; doubles on each further attempt.
  final Duration retryDelay;

  final RetryDelay delay;

  /// Safety stop for a server that ignores the requested range.
  final int maxPages;

  static Future<void> _defaultDelay(Duration d) => Future<void>.delayed(d);

  /// Runs [operation], retrying up to [maxAttempts] times.
  Future<T> withRetry<T>(Future<T> Function() operation, String what) async {
    Object? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await operation();
      } catch (e) {
        lastError = e;
        if (attempt < maxAttempts) {
          await delay(retryDelay * (1 << (attempt - 1)));
        }
      }
    }
    throw CloudTransferException(
      '$what failed after $maxAttempts attempts.',
      cause: lastError,
    );
  }

  /// Fetches every row by requesting consecutive ranges until an empty page.
  ///
  /// Continuing until an empty page (rather than stopping at the first short
  /// page) keeps this correct when the server's row cap is smaller than
  /// [pageSize]. Rows with the same `id` are kept once.
  Future<List<Map<String, dynamic>>> fetchAllPages(CloudPageFetcher fetch) async {
    final rows = <Map<String, dynamic>>[];
    final seenIds = <Object>{};
    var from = 0;
    for (var page = 0; page < maxPages; page++) {
      final to = from + pageSize - 1;
      final pageRows = await withRetry(
        () => fetch(from, to),
        'Reading page ${page + 1} (rows $from-$to)',
      );
      if (pageRows.isEmpty) return rows;

      var added = 0;
      for (final row in pageRows) {
        final id = row['id'];
        if (id != null && !seenIds.add(id)) continue; // duplicate
        rows.add(row);
        added++;
      }
      if (added == 0) {
        throw const CloudTransferException(
          'Pagination returned only rows already received; the result would '
          'be incomplete.',
        );
      }
      from += pageRows.length;
    }
    throw CloudTransferException('Stopped after $maxPages pages.');
  }

  /// Writes [rows] in chunks of [chunkSize], retrying each chunk. The writer
  /// should be idempotent (e.g. an upsert on a client-assigned id) so a
  /// retried chunk can never create duplicates.
  Future<void> uploadInChunks(
    List<Map<String, dynamic>> rows,
    CloudChunkWriter write,
  ) async {
    for (var i = 0; i < rows.length; i += chunkSize) {
      final end = (i + chunkSize < rows.length) ? i + chunkSize : rows.length;
      final chunk = rows.sublist(i, end);
      await withRetry(
        () => write(chunk),
        'Uploading readings ${i + 1}-$end of ${rows.length}',
      );
    }
  }
}
