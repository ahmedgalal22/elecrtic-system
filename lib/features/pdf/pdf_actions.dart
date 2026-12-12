import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'report_document.dart';

const pdfAndroidChannel = MethodChannel('electrician/pdf_files');

enum PdfAction { save, open, share }

Future<String?> performPdfAction(
  ReportDocument document,
  PdfAction action,
) async {
  final bytes = await renderReport(document);
  final safe = document.slug.replaceAll(RegExp('[^a-z0-9-]'), '');
  final name = 'electrician-${safe.isEmpty ? 'report' : safe}.pdf';
  if (action == PdfAction.save) {
    final uri = await FilePicker.saveFile(
      fileName: name,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    return uri == null ? null : 'تم حفظ ملف PDF.';
  }
  final root = Directory(
    '${(await getTemporaryDirectory()).path}/electrician_pdf',
  );
  if (await root.exists()) {
    final cutoff = DateTime.now().subtract(const Duration(hours: 24));
    await for (final entry in root.list(followLinks: false)) {
      if (entry is Directory &&
          (await entry.stat()).modified.isBefore(cutoff)) {
        try {
          await entry.delete(recursive: true);
        } on FileSystemException {
          /* retry on next export */
        }
      }
    }
  } else {
    await root.create(recursive: true);
  }
  final folder = await root.createTemp('report-');
  final path = File('${folder.path}/$name');
  try {
    await path.writeAsBytes(bytes, flush: true);
    if (action == PdfAction.open) {
      await pdfAndroidChannel.invokeMethod<void>('open', {'path': path.path});
      return null;
    }
    final result = await SharePlus.instance.share(
      ShareParams(files: [XFile(path.path, mimeType: 'application/pdf')]),
    );
    if (result.status == ShareResultStatus.dismissed) {
      await folder.delete(recursive: true);
    }
    return null;
  } catch (_) {
    await folder.delete(recursive: true);
    rethrow;
  }
}

class PdfActions extends StatefulWidget {
  const PdfActions(this.document, {super.key});
  final ReportDocument document;
  @override
  State<PdfActions> createState() => _PdfActionsState();
}

class _PdfActionsState extends State<PdfActions> {
  bool busy = false;
  Future<void> run(PdfAction action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final message = await performPdfAction(widget.document, action);
      if (mounted && message != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(switch (action) {
              PdfAction.save => 'تعذّر إنشاء ملف PDF أو حفظه.',
              PdfAction.open =>
                'تعذّر فتح PDF. تأكد من تثبيت تطبيق يدعم ملفات PDF.',
              PdfAction.share => 'تعذّرت مشاركة ملف PDF.',
            }),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      TextButton.icon(
        onPressed: busy ? null : () => run(PdfAction.save),
        icon: const Icon(Icons.save_alt),
        label: const Text('حفظ PDF'),
      ),
      TextButton.icon(
        onPressed: busy ? null : () => run(PdfAction.open),
        icon: const Icon(Icons.open_in_new),
        label: const Text('فتح PDF'),
      ),
      TextButton.icon(
        onPressed: busy ? null : () => run(PdfAction.share),
        icon: const Icon(Icons.share_outlined),
        label: const Text('مشاركة PDF'),
      ),
      if (busy)
        const Padding(
          padding: EdgeInsets.all(8),
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
    ],
  );
}
