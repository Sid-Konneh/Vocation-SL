import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';

import '../../core/platform/temp_dir.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/core_providers.dart';
import '../../providers/market_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/document_viewer.dart';

// ---------------------------------------------------------------------------
// Adding a file
// ---------------------------------------------------------------------------

enum _Source { camera, gallery, pdf, voice }

String _contentTypeFor(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}

/// Asks what to add (take a photo, choose a photo, PDF or voice note), then
/// uploads it. Returns null if the user cancels.
Future<GigAttachment?> addGigAttachment(BuildContext context, WidgetRef ref, {bool allowVoice = true}) async {
  final source = await showModalBottomSheet<_Source>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () => Navigator.pop(c, _Source.camera)),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose a photo'), onTap: () => Navigator.pop(c, _Source.gallery)),
        ListTile(leading: const Icon(Icons.picture_as_pdf_outlined), title: const Text('PDF file'), onTap: () => Navigator.pop(c, _Source.pdf)),
        if (allowVoice)
          ListTile(leading: const Icon(Icons.mic_none_rounded), title: const Text('Record a voice note'), onTap: () => Navigator.pop(c, _Source.voice)),
      ]),
    ),
  );
  if (source == null || !context.mounted) return null;

  try {
    Uint8List bytes;
    String name;
    GigFileKind kind;
    String type;
    int? duration;
    switch (source) {
      case _Source.camera:
      case _Source.gallery:
        final x = await ImagePicker().pickImage(
          source: source == _Source.camera ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 80,
        );
        if (x == null) return null;
        bytes = await x.readAsBytes();
        name = x.name.isEmpty ? 'photo.jpg' : x.name;
        kind = GigFileKind.image;
        type = _contentTypeFor(name);
      case _Source.pdf:
        final f = await ref.read(fileServiceProvider).pickDocument();
        if (f == null) return null;
        bytes = f.bytes;
        name = f.name;
        kind = GigFileKind.pdf;
        type = 'application/pdf';
      case _Source.voice:
        if (!context.mounted) return null;
        final rec = await showModalBottomSheet<_Recording>(
          context: context,
          isDismissible: false,
          enableDrag: false,
          builder: (_) => const _VoiceRecorderSheet(),
        );
        if (rec == null) return null;
        bytes = rec.bytes;
        name = rec.name;
        kind = GigFileKind.audio;
        type = rec.contentType;
        duration = rec.durationMs;
    }
    if (bytes.isEmpty) throw const _Empty();
    if (!context.mounted) return null;
    return await _withProgress(
      context,
      ref.read(marketBackendProvider).uploadGigFile(bytes, name, kind, contentType: type, durationMs: duration),
    );
  } on _Empty {
    if (context.mounted) showSnack(context, 'That file is empty. Try another one.', error: true);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
  return null;
}

class _Empty implements Exception {
  const _Empty();
}

Future<T> _withProgress<T>(BuildContext context, Future<T> work) async {
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(children: [SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)), SizedBox(width: 16), Text('Uploading…')]),
    ),
  ));
  try {
    return await work;
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

class _Recording {
  const _Recording(this.bytes, this.name, this.contentType, this.durationMs);
  final Uint8List bytes;
  final String name;
  final String contentType;
  final int durationMs;
}

/// Records a voice note of up to [GigAttachment.maxVoiceSeconds] seconds.
class _VoiceRecorderSheet extends StatefulWidget {
  const _VoiceRecorderSheet();

  @override
  State<_VoiceRecorderSheet> createState() => _VoiceRecorderSheetState();
}

class _VoiceRecorderSheetState extends State<_VoiceRecorderSheet> {
  final _rec = AudioRecorder();
  final _watch = Stopwatch();
  Timer? _tick;
  bool _recording = false;
  bool _busy = false;
  String? _error;
  late String _ext;
  late String _type;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_rec.dispose());
    super.dispose();
  }

  Future<void> _start() async {
    try {
      if (!await _rec.hasPermission()) {
        setState(() => _error = 'Vocation SL needs the microphone to record. Allow it in your phone or browser settings, then try again.');
        return;
      }
      // AAC (m4a) plays on every phone and browser; browsers that can't record
      // it get WAV instead.
      final aac = await _rec.isEncoderSupported(AudioEncoder.aacLc);
      final config = aac
          ? const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 48000, sampleRate: 22050, numChannels: 1)
          : const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1);
      _ext = aac ? 'm4a' : 'wav';
      _type = aac ? 'audio/mp4' : 'audio/wav';
      final path = kIsWeb ? '' : '${tempDirPath()}/voice-${DateTime.now().millisecondsSinceEpoch}.$_ext';
      await _rec.start(config, path: path);
      _watch.start();
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted) return;
        if (_watch.elapsed.inSeconds >= GigAttachment.maxVoiceSeconds) {
          unawaited(_stop());
        } else {
          setState(() {});
        }
      });
      setState(() => _recording = true);
    } catch (e) {
      setState(() => _error = 'Recording didn\'t start: $e');
    }
  }

  Future<void> _stop() async {
    if (_busy || !_recording) return;
    setState(() => _busy = true);
    _tick?.cancel();
    _watch.stop();
    try {
      final path = await _rec.stop();
      if (path == null) throw Exception('nothing was recorded');
      final bytes = await XFile(path).readAsBytes();
      if (!mounted) return;
      Navigator.pop(
        context,
        _Recording(bytes, 'voice-note-${DateTime.now().millisecondsSinceEpoch}.$_ext', _type, _watch.elapsedMilliseconds),
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Couldn\'t save the recording: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    _tick?.cancel();
    try {
      if (_recording) await _rec.cancel();
    } catch (_) {}
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final secs = _watch.elapsed.inSeconds;
    final left = GigAttachment.maxVoiceSeconds - secs;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Voice note', style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          if (_error != null)
            Text(_error!, textAlign: TextAlign.center, style: context.text.bodyMedium?.copyWith(color: AppColors.danger))
          else ...[
            Icon(Icons.mic_rounded, size: 48, color: _recording ? AppColors.danger : context.palette.muted),
            const SizedBox(height: 8),
            Text(_formatDuration(secs * 1000), style: context.text.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
            Text(_recording ? 'Recording… ${left}s left' : 'Starting…', style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _busy ? null : _cancel, child: const Text('Cancel'))),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _recording && !_busy && secs >= 1 ? _stop : null,
                icon: const Icon(Icons.stop_rounded),
                label: const Text('Stop and add'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

String _formatDuration(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// "Add a photo, PDF or voice note" button plus the files added so far, for
/// the task and service forms.
class GigAttachmentEditor extends ConsumerWidget {
  const GigAttachmentEditor({super.key, required this.files, required this.onChanged, this.allowVoice = true, this.label = 'Add a photo, PDF or voice note'});
  final List<GigAttachment> files;
  final ValueChanged<List<GigAttachment>> onChanged;
  final bool allowVoice;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (files.isNotEmpty) ...[
          GigAttachmentList(files: files, onRemove: (a) => onChanged([...files]..remove(a))),
          const SizedBox(height: 8),
        ],
        if (files.length < GigAttachment.maxPerItem)
          OutlinedButton.icon(
            onPressed: () async {
              final a = await addGigAttachment(context, ref, allowVoice: allowVoice);
              if (a != null) onChanged([...files, a]);
            },
            icon: const Icon(Icons.attach_file_rounded),
            label: Text(label),
          ),
        Text('Up to ${GigAttachment.maxPerItem} files. Voice notes up to ${GigAttachment.maxVoiceSeconds ~/ 60} minutes.',
            style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
      ]);
}

// ---------------------------------------------------------------------------
// Showing files
// ---------------------------------------------------------------------------

/// Photos as thumbnails, PDFs as tiles and voice notes as players.
class GigAttachmentList extends StatelessWidget {
  const GigAttachmentList({super.key, required this.files, this.onRemove, this.compact = false});
  final List<GigAttachment> files;
  final ValueChanged<GigAttachment>? onRemove;
  final bool compact;

  Widget _removable(GigAttachment a, Widget child) => onRemove == null
      ? child
      : Stack(clipBehavior: Clip.none, children: [
          child,
          Positioned(
            top: -6,
            right: -6,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => onRemove!(a),
                child: const Padding(padding: EdgeInsets.all(3), child: Icon(Icons.close_rounded, size: 16, color: Colors.white)),
              ),
            ),
          ),
        ]);

  @override
  Widget build(BuildContext context) {
    final images = files.where((a) => a.kind == GigFileKind.image).toList();
    final others = files.where((a) => a.kind != GigFileKind.image).toList();
    final size = compact ? 140.0 : 92.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (images.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final a in images) _removable(a, _Thumb(file: a, size: size)),
        ]),
      for (final a in others)
        Padding(
          padding: EdgeInsets.only(top: images.isEmpty && a == others.first ? 0 : 8),
          child: _removable(a, a.kind == GigFileKind.audio ? VoiceNotePlayer(file: a) : _PdfTile(file: a)),
        ),
    ]);
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.file, required this.size});
  final GigAttachment file;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: file.url.isEmpty
              ? null
              : () => showDialog<void>(
                    context: context,
                    builder: (c) => Dialog(
                      insetPadding: const EdgeInsets.all(12),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(children: [
                        InteractiveViewer(child: Image.network(file.url, fit: BoxFit.contain)),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: IconButton.filledTonal(tooltip: 'Close', onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close_rounded)),
                        ),
                      ]),
                    ),
                  ),
          child: Container(
            width: size,
            height: size,
            color: context.palette.surface,
            child: file.url.isEmpty
                ? const Icon(Icons.image_outlined)
                : Image.network(
                    file.url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
                    loadingBuilder: (_, child, p) => p == null ? child : const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                  ),
          ),
        ),
      );
}

class _PdfTile extends StatelessWidget {
  const _PdfTile({required this.file});
  final GigAttachment file;

  @override
  Widget build(BuildContext context) => Material(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => viewDocument(
            context,
            title: file.name,
            fileName: file.name,
            format: DocumentFormat.pdf,
            storagePath: file.url.isEmpty ? null : file.path,
            loadUrl: (_) async => file.url,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.picture_as_pdf_outlined, color: AppColors.danger),
              const SizedBox(width: 10),
              Flexible(child: Text(file.name.isEmpty ? 'PDF' : file.name, overflow: TextOverflow.ellipsis)),
            ]),
          ),
        ),
      );
}

/// Play / pause for a voice note, with its length and progress.
class VoiceNotePlayer extends StatefulWidget {
  const VoiceNotePlayer({super.key, required this.file});
  final GigAttachment file;

  @override
  State<VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<VoiceNotePlayer> {
  final _player = AudioPlayer();
  final _subs = <StreamSubscription<Object?>>[];
  PlayerState _state = PlayerState.stopped;
  Duration _pos = Duration.zero;
  Duration? _len;

  @override
  void initState() {
    super.initState();
    if (widget.file.durationMs != null) _len = Duration(milliseconds: widget.file.durationMs!);
    _subs
      ..add(_player.onPlayerStateChanged.listen((s) => mounted ? setState(() => _state = s) : null))
      ..add(_player.onPositionChanged.listen((p) => mounted ? setState(() => _pos = p) : null))
      ..add(_player.onDurationChanged.listen((d) => mounted && d > Duration.zero ? setState(() => _len = d) : null))
      ..add(_player.onPlayerComplete.listen((_) => mounted ? setState(() => _pos = Duration.zero) : null));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      if (_state == PlayerState.playing) {
        await _player.pause();
      } else if (_state == PlayerState.paused) {
        await _player.resume();
      } else {
        await _player.play(UrlSource(widget.file.url));
      }
    } catch (e) {
      if (mounted) showSnack(context, 'Couldn\'t play this voice note.', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playing = _state == PlayerState.playing;
    final total = _len?.inMilliseconds ?? 0;
    final progress = total == 0 ? 0.0 : (_pos.inMilliseconds / total).clamp(0.0, 1.0);
    return Container(
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
      decoration: BoxDecoration(color: context.palette.surface, borderRadius: BorderRadius.circular(24)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          tooltip: playing ? 'Pause' : 'Play voice note',
          onPressed: widget.file.url.isEmpty ? null : _toggle,
          icon: Icon(playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded, size: 34, color: context.colors.primary),
        ),
        Flexible(child: SizedBox(width: 140, child: LinearProgressIndicator(value: progress, minHeight: 4, borderRadius: BorderRadius.circular(4)))),
        const SizedBox(width: 10),
        Text(_formatDuration(playing || _pos > Duration.zero ? _pos.inMilliseconds : total), style: context.text.labelMedium),
      ]),
    );
  }
}
