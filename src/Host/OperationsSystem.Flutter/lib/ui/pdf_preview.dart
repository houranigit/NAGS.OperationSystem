import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../data/session.dart';

Future<void> showAttachmentPdf(
  BuildContext context, {
  required Uint8List bytes,
  required String fileName,
  required VoidCallback requireActive,
}) => showPdfPreview(
  context,
  title: fileName,
  requireActive: requireActive,
  load: () async {
    requireActive();
    if (!hasPdfHeader(bytes)) {
      throw const OperationsException('This PDF attachment could not be read.');
    }
    return PdfPreviewDocument(bytes, safePdfName(fileName) ?? 'Attachment.pdf');
  },
);

bool hasPdfHeader(Uint8List bytes) =>
    bytes.length >= 5 && String.fromCharCodes(bytes.take(5)) == '%PDF-';

String? safePdfName(String? value) {
  final name = value?.trim();
  if (name == null || !name.toLowerCase().endsWith('.pdf')) return null;
  final clean = name
      .substring(0, name.length - 4)
      .replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), '-')
      .trim();
  if (clean.isEmpty) return null;
  return '${clean.length > 80 ? clean.substring(0, 80) : clean}.pdf';
}

class PdfPreviewDocument {
  const PdfPreviewDocument(this.bytes, this.name);

  final Uint8List bytes;
  final String name;
  Uint8List build(Object _) => bytes;
}

Future<void> showPdfPreview(
  BuildContext context, {
  required String title,
  required VoidCallback requireActive,
  required Future<PdfPreviewDocument> Function() load,
  String? subtitle,
  bool enablePageNavigation = false,
  String Function(BuildContext, String)? localize,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _PdfPreviewPage(
      title: title,
      subtitle: subtitle,
      enablePageNavigation: enablePageNavigation,
      requireActive: requireActive,
      load: load,
      localize: localize,
    ),
  ),
);

class _PdfPreviewPage extends StatefulWidget {
  const _PdfPreviewPage({
    required this.title,
    this.subtitle,
    required this.enablePageNavigation,
    required this.requireActive,
    required this.load,
    this.localize,
  });

  final String title;
  final String? subtitle;
  final bool enablePageNavigation;
  final VoidCallback requireActive;
  final Future<PdfPreviewDocument> Function() load;
  final String Function(BuildContext, String)? localize;

  @override
  State<_PdfPreviewPage> createState() => _PdfPreviewPageState();
}

class _PdfPreviewPageState extends State<_PdfPreviewPage> {
  late Future<PdfPreviewDocument> _document = widget.load();
  var _renderer = GlobalKey<PdfPreviewCustomState>();
  PdfPreviewDocument? _rendered;
  PrintingInfo _printing = PrintingInfo.unavailable;
  bool _acting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_readCapabilities());
  }

  Future<void> _readCapabilities() async {
    try {
      final printing = await Printing.info();
      if (mounted) setState(() => _printing = printing);
    } on Exception {
      // The document picker remains available if printing is unavailable.
    }
  }

  String _label(String message) {
    final translated = Localizations.localeOf(context).languageCode == 'ar'
        ? _pdfArabic[message]
        : null;
    return translated ?? widget.localize?.call(context, message) ?? message;
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_label(message))));
  }

  Future<void> _act(
    PdfPreviewDocument pdf,
    String failure,
    Future<void> Function() action,
  ) async {
    if (_acting || !identical(_rendered, pdf)) return;
    setState(() => _acting = true);
    try {
      widget.requireActive();
      await action();
    } on OperationsException catch (exception) {
      _notice(exception.message);
    } on Exception {
      _notice(failure);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  void _save(PdfPreviewDocument pdf) => unawaited(
    _act(pdf, 'Could not save this PDF.', () async {
      final destination = FilePicker.supportsSaveFileFromStream
          ? await FilePicker.saveFileFromStream(
              fileName: pdf.name,
              mimeType: 'application/pdf',
              data: _bytesForDestination(pdf),
            )
          : await FilePicker.saveFile(
              fileName: pdf.name,
              bytes: pdf.bytes,
              mimeType: 'application/pdf',
            );
      if (destination != null) _notice('PDF saved.');
    }),
  );

  Stream<Uint8List> _bytesForDestination(PdfPreviewDocument pdf) async* {
    // The picker subscribes only once the user chooses where to save.
    if (!mounted || !identical(_rendered, pdf)) {
      throw const OperationsException('Could not save this PDF.');
    }
    widget.requireActive();
    yield pdf.bytes;
  }

  void _share(PdfPreviewDocument pdf, BuildContext anchor) {
    final box = anchor.findRenderObject();
    final bounds = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    unawaited(
      _act(pdf, 'Could not share this PDF.', () async {
        if (!await Printing.sharePdf(
          bytes: pdf.bytes,
          filename: pdf.name,
          bounds: bounds,
        )) {
          _notice('Could not share this PDF.');
        }
      }),
    );
  }

  Widget _retryNotice(String message, {Widget? progress}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          ?progress,
          Semantics(
            liveRegion: progress != null,
            child: Text(_label(message), textAlign: TextAlign.center),
          ),
          OutlinedButton(
            onPressed: () {
              final document = widget.load();
              setState(() {
                _document = document;
                _renderer = GlobalKey<PdfPreviewCustomState>();
                _rendered = null;
              });
            },
            child: Text(_label('Retry')),
          ),
        ],
      ),
    ),
  );

  Widget _actions(PdfPreviewDocument pdf) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLowest,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.symmetric(horizontal: 12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 6,
            children: [
              if (_printing.canPrint)
                IconButton(
                  tooltip: _label('Print PDF'),
                  onPressed: _acting
                      ? null
                      : () => _act(pdf, 'Could not print this PDF.', () async {
                          await Printing.layoutPdf(
                            onLayout: pdf.build,
                            name: pdf.name,
                            dynamicLayout: false,
                          );
                        }),
                  icon: const Icon(Icons.print_outlined),
                ),
              OutlinedButton.icon(
                onPressed: _acting ? null : () => _save(pdf),
                icon: const Icon(Icons.download_outlined),
                label: Text(_label('Download PDF')),
              ),
              if (_printing.canShare)
                Builder(
                  builder: (anchor) => FilledButton.icon(
                    onPressed: _acting ? null : () => _share(pdf, anchor),
                    icon: const Icon(Icons.ios_share_outlined),
                    label: Text(_label('Share PDF')),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview(PdfPreviewDocument pdf, ColorScheme colors) {
    final renderer = _renderer;
    final progress = CircularProgressIndicator.adaptive(
      semanticsLabel: _label('Loading PDF preview'),
    );
    return PdfPreviewCustom(
      key: renderer,
      build: pdf.build,
      maxPageWidth: 760,
      previewPageMargin: const EdgeInsets.all(14),
      scrollViewDecoration: BoxDecoration(color: colors.surfaceContainer),
      pagesBuilder: widget.enablePageNavigation
          ? (_, pages) => _PdfPagePager(
              pages: pages,
              pageLabel: _label('Page {page} of {total}'),
              previousLabel: _label('Previous page'),
              nextLabel: _label('Next page'),
            )
          : null,
      loadingWidget: _PdfRasterLoading(
        loading: Center(child: progress),
        slow: _retryNotice(
          'Preview is taking longer than expected.',
          progress: progress,
        ),
        onReplaced: () {
          // The plugin replaces its loading widget when it renders a page or
          // reports a failure. Only a rasterized page unlocks these actions.
          if (mounted &&
              identical(renderer, _renderer) &&
              renderer.currentState?.pages.isNotEmpty == true &&
              !identical(_rendered, pdf)) {
            setState(() => _rendered = pdf);
          }
        },
      ),
      onError: (_, _) => _retryNotice('Could not display this PDF.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = widget.localize?.call(context, widget.title) ?? widget.title;
    final subtitle = widget.subtitle;
    return FutureBuilder<PdfPreviewDocument>(
      future: _document,
      builder: (context, snapshot) {
        final loaded = snapshot.connectionState == ConnectionState.done;
        final pdf = loaded ? snapshot.data : null;
        final error = snapshot.error;
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: subtitle == null ? null : 72,
            title: subtitle == null
                ? Text(title)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
          ),
          body: !loaded
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 12,
                    children: [
                      const CircularProgressIndicator.adaptive(),
                      Text(_label('Preparing PDF')),
                    ],
                  ),
                )
              : pdf == null
              ? _retryNotice(
                  error is OperationsException
                      ? error.message
                      : 'Could not prepare this PDF.',
                )
              : _preview(pdf, colors),
          bottomNavigationBar: pdf == null || !identical(pdf, _rendered)
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_acting)
                      LinearProgressIndicator(
                        semanticsLabel: _label('Preparing export'),
                      ),
                    _actions(pdf),
                  ],
                ),
        );
      },
    );
  }
}

class _PdfPagePager extends StatefulWidget {
  const _PdfPagePager({
    required this.pages,
    required this.pageLabel,
    required this.previousLabel,
    required this.nextLabel,
  });

  final List<PdfPreviewPageData> pages;
  final String pageLabel;
  final String previousLabel;
  final String nextLabel;

  @override
  State<_PdfPagePager> createState() => _PdfPagePagerState();
}

class _PdfPagePagerState extends State<_PdfPagePager> {
  final _controller = PageController();
  var _page = 0;
  var _zoomed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goToPage(int page) {
    if (!_controller.hasClients) return;
    if (_zoomed) setState(() => _zoomed = false);
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpToPage(page);
    } else {
      unawaited(
        _controller.animateToPage(
          page,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final numbers = MaterialLocalizations.of(context);
    final pageCount = widget.pages.length;
    String pageLabel(int index) => widget.pageLabel
        .replaceFirst('{page}', numbers.formatDecimal(index + 1))
        .replaceFirst('{total}', numbers.formatDecimal(pageCount));

    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _controller,
            itemCount: pageCount,
            physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
            onPageChanged: (page) => setState(() {
              _page = page;
              _zoomed = false;
            }),
            itemBuilder: (_, index) {
              final page = widget.pages[index];
              final preview = Padding(
                padding: const EdgeInsets.all(14),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: page.aspectRatio,
                    child: ColoredBox(
                      color: Colors.white,
                      child: Image(
                        image: page.image,
                        fit: BoxFit.contain,
                        semanticLabel: pageLabel(index),
                      ),
                    ),
                  ),
                ),
              );
              return GestureDetector(
                onDoubleTap: index == _page
                    ? () => setState(() => _zoomed = !_zoomed)
                    : null,
                child: _zoomed && index == _page
                    ? InteractiveViewer(maxScale: 5, child: preview)
                    : preview,
              );
            },
          ),
        ),
        if (pageCount > 1) ...[
          const Divider(height: 1),
          Material(
            color: theme.colorScheme.surface,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: widget.previousLabel,
                    onPressed: _page > 0 ? () => _goToPage(_page - 1) : null,
                    icon: const Icon(Icons.arrow_back),
                  ),
                  Flexible(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        pageLabel(_page),
                        style: theme.textTheme.labelLarge,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: widget.nextLabel,
                    onPressed: _page < pageCount - 1
                        ? () => _goToPage(_page + 1)
                        : null,
                    icon: const Icon(Icons.arrow_forward),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PdfRasterLoading extends StatefulWidget {
  const _PdfRasterLoading({
    required this.loading,
    required this.slow,
    required this.onReplaced,
  });

  final Widget loading;
  final Widget slow;
  final VoidCallback onReplaced;

  @override
  State<_PdfRasterLoading> createState() => _PdfRasterLoadingState();
}

class _PdfRasterLoadingState extends State<_PdfRasterLoading> {
  late final Timer _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 10), () {
      setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    final onReplaced = widget.onReplaced;
    WidgetsBinding.instance.addPostFrameCallback((_) => onReplaced());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _slow ? widget.slow : widget.loading;
}

const _pdfArabic = {
  'Retry': 'إعادة المحاولة',
  'Sign in to continue.': 'سجّل الدخول للمتابعة.',
  'Preparing PDF': 'جارٍ تجهيز ملف PDF',
  'Preparing export': 'جارٍ تجهيز التصدير',
  'Loading PDF preview': 'جارٍ تحميل معاينة ملف PDF',
  'Page {page} of {total}': 'الصفحة {page} من {total}',
  'Previous page': 'الصفحة السابقة',
  'Next page': 'الصفحة التالية',
  'Preview is taking longer than expected.':
      'تستغرق معاينة ملف PDF وقتًا أطول من المتوقع.',
  'Could not prepare this PDF.': 'تعذر تجهيز ملف PDF هذا.',
  'Could not display this PDF.': 'تعذر عرض ملف PDF هذا.',
  'This PDF attachment could not be read.': 'تعذرت قراءة مرفق PDF هذا.',
  'Print PDF': 'طباعة ملف PDF',
  'Download PDF': 'تنزيل ملف PDF',
  'Share PDF': 'مشاركة ملف PDF',
  'Could not print this PDF.': 'تعذرت طباعة ملف PDF هذا.',
  'Could not share this PDF.': 'تعذرت مشاركة ملف PDF هذا.',
  'Could not save this PDF.': 'تعذر حفظ ملف PDF هذا.',
  'PDF saved.': 'تم حفظ ملف PDF.',
};
