import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'artist_api.dart';

const Color _popPink = Color(0xFFFF2D87);
const Color _popPurple = Color(0xFF7C3AED);
const Color _popYellow = Color(0xFFFFD43B);
const Color _canvasBackground = Color(0xFFFDF7F2);

void main() {
  runApp(const ArtistStudioApp());
}

class ArtistStudioApp extends StatelessWidget {
  const ArtistStudioApp({super.key, this.api});

  final ArtistApi? api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Andy Warhol Artist Studio',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _popPink),
        scaffoldBackgroundColor: _canvasBackground,
      ),
      home: ArtistStudioPage(api: api),
    );
  }
}

class ArtistStudioPage extends StatefulWidget {
  const ArtistStudioPage({super.key, this.api});

  final ArtistApi? api;

  @override
  State<ArtistStudioPage> createState() => _ArtistStudioPageState();
}

class _ArtistStudioPageState extends State<ArtistStudioPage> {
  late final ArtistApi _api;
  late final bool _ownsApi;
  final SpeechToText _speech = SpeechToText();

  final TextEditingController _artPromptController = TextEditingController();
  final TextEditingController _chatController = TextEditingController();
  final ScrollController _chatScrollController = ScrollController();

  String _localBaseUrl = 'http://192.168.1.100:8000';
  String _cloudBaseUrl = 'http://34.118.54.20:8000';

  Uint8List? _artImageBytes;
  String _resolutionText = 'Resolution: —';
  final List<ChatMessage> _chatMessages = <ChatMessage>[];

  bool _gpuBusy = false;
  bool _chatBusy = false;
  bool _cloudBusy = false;
  bool _isListening = false;

  bool get _busy => _gpuBusy || _cloudBusy;

  @override
  void initState() {
    super.initState();
    _ownsApi = widget.api == null;
    _api = widget.api ?? ArtistApi();
  }

  @override
  void dispose() {
    _artPromptController.dispose();
    _chatController.dispose();
    _chatScrollController.dispose();
    unawaited(_speech.cancel());
    if (_ownsApi) {
      _api.dispose();
    }
    super.dispose();
  }

  void _showSnack(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyMessage(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) {
      return;
    }
    _showSnack('Message copied to clipboard.');
  }

  void _scrollChatToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_chatScrollController.hasClients) {
        return;
      }
      _chatScrollController.animateTo(
        _chatScrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _openSettingsDialog() async {
    final result = await showDialog<_SettingsResult>(
      context: context,
      builder: (_) =>
          _SettingsDialog(localUrl: _localBaseUrl, cloudUrl: _cloudBaseUrl),
    );
    if (result != null && mounted) {
      setState(() {
        if (result.localUrl.isNotEmpty) {
          _localBaseUrl = result.localUrl;
        }
        if (result.cloudUrl.isNotEmpty) {
          _cloudBaseUrl = result.cloudUrl;
        }
        _resolutionText = 'Resolution: —';
      });
    }
  }

  Future<void> _toggleListening() async {
    if (_busy) {
      return;
    }
    if (_isListening) {
      await _speech.stop();
      if (!mounted) {
        return;
      }
      setState(() => _isListening = false);
      return;
    }
    try {
      final available = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) {
            return;
          }
          if (status == 'done' || status == 'notListening') {
            setState(() => _isListening = false);
          }
        },
        onError: (error) {
          if (!mounted) {
            return;
          }
          setState(() => _isListening = false);
          _showSnack('Speech recognition error: ${error.errorMsg}');
        },
      );
      if (!available) {
        if (!mounted) {
          return;
        }
        _showSnack('Speech recognition is not available on this device.');
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() => _isListening = true);
      await _speech.listen(
        onResult: (result) {
          if (!mounted) {
            return;
          }
          // Write the on-device transcript into the Chat input before the user presses Send.
          final words = result.recognizedWords;
          _chatController.value = TextEditingValue(
            text: words,
            selection: TextSelection.collapsed(offset: words.length),
          );
        },
        listenOptions: SpeechListenOptions(
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 3),
          partialResults: true,
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _isListening = false);
      _showSnack('Speech recognition failed: $error');
    }
  }

  Future<void> _paint() async {
    if (_busy) {
      return;
    }
    final prompt = _artPromptController.text.trim();
    if (prompt.isEmpty) {
      _showSnack('Enter a prompt before painting.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _gpuBusy = true);
    try {
      final image = await _api.generateImage(
        baseUrl: _localBaseUrl,
        prompt: prompt,
      );
      final bytes = await _api.fetchImage(
        baseUrl: _localBaseUrl,
        imageUrl: image.imageUrl,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _artImageBytes = bytes;
        _resolutionText = 'Resolution: —';
      });
      _showSnack(
        'Artwork generated (${image.width}x${image.height}, ${image.elapsedSeconds}s).',
      );
    } on ApiException catch (error) {
      if (mounted) {
        _showSnack(error.message);
      }
    } catch (error) {
      if (mounted) {
        _showSnack('Unexpected error while painting: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _gpuBusy = false);
      }
    }
  }

  Future<void> _checkResolution() async {
    if (_busy) {
      return;
    }
    final bytes = _artImageBytes;
    if (bytes == null) {
      _showSnack('Paint an image first.');
      return;
    }
    setState(() => _cloudBusy = true);
    try {
      final result = await _api.getResolution(
        baseUrl: _cloudBaseUrl,
        imageBytes: bytes,
      );
      if (!mounted) {
        return;
      }
      setState(() => _resolutionText = 'Resolution: ${result.summary}');
    } on ApiException catch (error) {
      if (mounted) {
        _showSnack(error.message);
      }
    } catch (error) {
      if (mounted) {
        _showSnack('Unexpected error while reading resolution: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _cloudBusy = false);
      }
    }
  }

  Future<void> _colorize() async {
    if (_busy) {
      return;
    }
    final bytes = _artImageBytes;
    if (bytes == null) {
      _showSnack('Paint an image first.');
      return;
    }
    setState(() => _cloudBusy = true);
    try {
      final converted = await _api.convertToGrayscale(
        baseUrl: _cloudBaseUrl,
        imageBytes: bytes,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _artImageBytes = converted;
        _resolutionText = 'Resolution: —';
      });
      _showSnack('Grayscale conversion applied.');
    } on ApiException catch (error) {
      if (mounted) {
        _showSnack(error.message);
      }
    } catch (error) {
      if (mounted) {
        _showSnack('Unexpected error during colorize: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _cloudBusy = false);
      }
    }
  }

  Future<void> _sendChat() async {
    if (_busy) {
      return;
    }
    final text = _chatController.text.trim();
    if (text.isEmpty) {
      _showSnack('Type or dictate a message first.');
      return;
    }
    FocusScope.of(context).unfocus();
    final userMessage = ChatMessage(role: 'user', content: text);
    _chatController.clear();
    setState(() {
      _chatMessages.add(userMessage);
      _gpuBusy = true;
      _chatBusy = true;
    });
    _scrollChatToEnd();
    try {
      final reply = await _api.chat(
        baseUrl: _localBaseUrl,
        messages: List<ChatMessage>.unmodifiable(_chatMessages),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _chatMessages.add(ChatMessage(role: 'assistant', content: reply));
        // Copy the LLM-generated image prompt up into the Art Studio prompt box.
        _artPromptController.value = TextEditingValue(
          text: reply,
          selection: TextSelection.collapsed(offset: reply.length),
        );
      });
    } on ApiException catch (error) {
      if (mounted) {
        _showSnack(error.message);
      }
    } catch (error) {
      if (mounted) {
        _showSnack('Unexpected error while chatting: $error');
      }
    } finally {
      if (mounted) {
        setState(() {
          _gpuBusy = false;
          _chatBusy = false;
        });
        _scrollChatToEnd();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),
              const SizedBox(height: 16),
              _buildArtStudio(context),
              const SizedBox(height: 16),
              _buildChatStudio(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFF2D87), Color(0xFF7C3AED)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33FF2D87),
            blurRadius: 12,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 60,
            height: 60,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: _popYellow, width: 3),
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/images/andy_warhol_logo.jpg',
                key: const Key('artist-logo'),
                width: 50,
                height: 50,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Center(
                  child: Text(
                    'AW',
                    style: TextStyle(
                      color: Colors.black,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Andy Warhol',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Pop Art Studio',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('settings-button'),
            tooltip: 'Runtime settings',
            onPressed: _busy ? null : _openSettingsDialog,
            icon: const Icon(Icons.settings, color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildArtStudio(BuildContext context) {
    return Card(
      color: Colors.white,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome, color: _popPink),
                const SizedBox(width: 8),
                Text(
                  'Art Studio',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.center,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F0FF),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE4D8FF)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _artImageBytes == null
                        ? _artPlaceholder()
                        : Image.memory(
                            _artImageBytes!,
                            key: const Key('art-image'),
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => _artPlaceholder(
                              message: 'Unable to display image',
                            ),
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('prompt-input'),
              controller: _artPromptController,
              minLines: 2,
              maxLines: 3,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                labelText: 'Prompt',
                hintText: 'Describe your Pop Art idea...',
                prefixIcon: const Icon(Icons.edit_outlined),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('paint-button'),
                onPressed: _busy ? null : _paint,
                icon: _gpuBusy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.brush),
                label: Text(_gpuBusy ? 'Painting...' : 'Paint'),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('resolution-button'),
                    onPressed: _busy ? null : _checkResolution,
                    icon: const Icon(Icons.aspect_ratio),
                    label: const Text('Resolution'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('colorize-button'),
                    onPressed: _busy ? null : _colorize,
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('colorize'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F0FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE4D8FF)),
              ),
              child: Text(
                _resolutionText,
                key: const Key('resolution-readout'),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: _popPurple,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _artPlaceholder({String message = 'Your artwork will appear here'}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.image_outlined, size: 56, color: _popPurple),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.black54,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatStudio(BuildContext context) {
    return Card(
      color: Colors.white,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.chat_bubble_outline, color: _popPurple),
                const SizedBox(width: 8),
                Text(
                  'Chat Studio',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              key: const Key('chat-log'),
              height: 240,
              decoration: BoxDecoration(
                color: const Color(0xFFFAFAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE7E7F0)),
              ),
              clipBehavior: Clip.antiAlias,
              child: _chatMessages.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'Chat with Andy or use the mic to dictate a prompt.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.black54),
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _chatScrollController,
                      padding: const EdgeInsets.all(10),
                      itemCount: _chatMessages.length,
                      itemBuilder: (context, index) {
                        final message = _chatMessages[index];
                        return _ChatBubble(
                          message: message,
                          copyKey: Key('copy-message-$index'),
                          onCopy: () => _copyMessage(message.content),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton.filledTonal(
                  key: const Key('mic-button'),
                  tooltip: _isListening ? 'Stop listening' : 'Speak',
                  onPressed: _busy ? null : _toggleListening,
                  icon: Icon(
                    _isListening ? Icons.stop_circle : Icons.mic,
                    color: _isListening ? Colors.redAccent : _popPurple,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    key: const Key('chat-input'),
                    controller: _chatController,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                      hintText: 'Type or dictate a message...',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('send-button'),
                  onPressed: _busy ? null : _sendChat,
                  icon: _chatBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send, size: 18),
                  label: const Text('Send'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsResult {
  const _SettingsResult({required this.localUrl, required this.cloudUrl});

  final String localUrl;
  final String cloudUrl;
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({required this.localUrl, required this.cloudUrl});

  final String localUrl;
  final String cloudUrl;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  late final TextEditingController _localController;
  late final TextEditingController _cloudController;

  @override
  void initState() {
    super.initState();
    _localController = TextEditingController(text: widget.localUrl);
    _cloudController = TextEditingController(text: widget.cloudUrl);
  }

  @override
  void dispose() {
    _localController.dispose();
    _cloudController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Runtime Settings'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Backend 1 — Local AI (chat + Paint)'),
            const SizedBox(height: 6),
            TextField(
              key: const Key('settings-local-url'),
              controller: _localController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Backend 1 URL',
                hintText: 'http://192.168.x.x:8000',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            const Text('Backend 2 — Cloud tools (Resolution + colorize)'),
            const SizedBox(height: 6),
            TextField(
              key: const Key('settings-cloud-url'),
              controller: _cloudController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Backend 2 URL',
                hintText: 'http://<VM_IP>:8000',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('settings-cancel-button'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('settings-save-button'),
          onPressed: () => Navigator.of(context).pop(
            _SettingsResult(
              localUrl: ArtistApi.normalizeBaseUrl(_localController.text),
              cloudUrl: ArtistApi.normalizeBaseUrl(_cloudController.text),
            ),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({
    required this.message,
    required this.copyKey,
    required this.onCopy,
  });

  final ChatMessage message;
  final Key copyKey;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final labelColor = isUser
        ? const Color(0xFFB0185E)
        : const Color(0xFF1D4ED8);
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 280),
        decoration: BoxDecoration(
          color: isUser ? const Color(0xFFFFD6E7) : const Color(0xFFE6F4FF),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(isUser ? 14 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 14),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isUser ? 'You' : 'Andy Warhol',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: labelColor,
                  ),
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: 'Copy message',
                  child: InkWell(
                    key: copyKey,
                    onTap: onCopy,
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.copy_rounded,
                        size: 14,
                        color: labelColor,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            SelectableText(
              message.content,
              style: const TextStyle(fontSize: 14, height: 1.3),
            ),
          ],
        ),
      ),
    );
  }
}
