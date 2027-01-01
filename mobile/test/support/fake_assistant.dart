import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:jarvis_mobile/core/voice/voice_service.dart';

class FakeVoice implements VoiceInteractionService {
  bool available = true;
  bool isListening = false;
  final List<String?> locales = [];
  final List<String> spoken = [];

  /// Whether a reply goes on until [finishSpeaking].
  bool speaksLong = false;
  bool isSilenced = false;
  VoidCallback? finishSpeaking;
  late void Function(String words, bool isFinal) say;
  late void Function(String message) fail;

  @override
  Future<bool> initializeSpeech() async => available;

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
    void Function(String message)? onError,
    void Function(bool listening)? onStatusChanged,
    String? localeId,
  }) async {
    isListening = true;
    locales.add(localeId);
    say = (words, isFinal) {
      if (isFinal) {
        isListening = false;
      }
      onResult(words, isFinal);
    };
    fail = onError!;
  }

  @override
  Future<void> stopListening() async => isListening = false;

  @override
  Future<void> cancelListening() async => isListening = false;

  @override
  Future<void> speak(
    String text, {
    String? languageCode,
    VoidCallback? onComplete,
  }) async {
    spoken.add(text);
    if (speaksLong) {
      finishSpeaking = onComplete;
    } else {
      onComplete?.call();
    }
  }

  @override
  Future<void> stopSpeaking() async => isSilenced = true;

  @override
  Future<void> dispose() async {}
}

class AssistantServer {
  bool started = true;
  bool hasModel = true;

  /// What the assistant says, and whether it wants to do something.
  String reply = 'I will remind you.';
  bool hasProposal = true;
  String proposalType = 'create_reminder';

  /// Whether it did something without asking.
  bool executes = false;

  /// The data of an error that comes instead of the reply.
  String? streamError;

  /// Holds the answer back until it is completed.
  Completer<void>? holds;

  /// Every call, such as `GET /api/v1/tasks`.
  final List<String> calls = [];

  /// Messages of a conversation from before, sent after a moment.
  bool hasEarlierConversation = false;
  final List<String> asked = [];
  final List<Map<String, dynamic>> tasks = [];

  Future<http.StreamedResponse> handle(
    http.BaseRequest request,
    http.ByteStream body,
  ) async {
    http.StreamedResponse answer(
      String text, {
      int status = 200,
      String type = 'application/json',
    }) => http.StreamedResponse(
      Stream.value(utf8.encode(text)),
      status,
      headers: {'content-type': type},
      request: request,
    );
    http.StreamedResponse json(Object value, [int status = 200]) =>
        answer(jsonEncode(value), status: status);

    if (!started) {
      throw http.ClientException('off');
    }
    final path = request.url.path;
    calls.add('${request.method} $path');
    final text = await body.bytesToString();
    if (path.endsWith('/messages') && request.method == 'POST') {
      asked.add((jsonDecode(text) as Map)['content'] as String);
      if (!hasModel) {
        return json({
          'error': {
            'code': 'LLM_NOT_CONFIGURED',
            'message': 'No model is set up.',
          },
        }, 400);
      }
      await holds?.future;
      if (streamError case final error?) {
        return answer(
          'event: error\ndata: $error\n\n',
          type: 'text/event-stream',
        );
      }
      return answer(
        'event: token\ndata: ${jsonEncode({'delta': reply})}\n\n'
        '${hasProposal ? 'event: action_proposal\ndata: {"proposal_id":"p1",'
                  '"action_type":"$proposalType","risk_level":"3",'
                  '"summary":"Pay rent","payload":{"title":"Pay rent"}}\n\n' : ''}'
        '${executes ? 'event: action_executed\ndata: {"proposal_id":"p1",'
                  '"action_type":"create_task","risk_level":"2","can_undo":true,'
                  '"summary":"Milk","payload":{"title":"Milk"}}\n\n' : ''}'
        'event: done\ndata: {}\n\n',
        type: 'text/event-stream',
      );
    }
    if (path.startsWith('/api/v1/actions/')) {
      return json({
        'status': path.endsWith('/approve') ? 'executed' : 'rejected',
        'can_undo': true,
        'result': <String, Object>{},
      });
    }
    if (path == '/api/v1/tasks' && request.method == 'POST') {
      final task = <String, dynamic>{
        'id': 't${tasks.length}',
        'status': 'todo',
        'created_at': '2026-12-26T08:00:00Z',
        'updated_at': '2026-12-26T08:00:00Z',
        ...(jsonDecode(text) as Map).cast<String, dynamic>(),
      };
      tasks.add(task);
      return json(task, 201);
    }
    if (hasEarlierConversation && path.startsWith('/api/v1/conversations')) {
      final conversation = <String, dynamic>{
        'id': 'c0',
        'title': 'Earlier',
        'created_at': '2026-12-25T08:00:00Z',
        'updated_at': '2026-12-25T08:00:00Z',
      };
      await Future<void>.delayed(const Duration(seconds: 2));
      if (path == '/api/v1/conversations') {
        return json({
          'items': [conversation],
          'total': 1,
        });
      }
      return json({
        ...conversation,
        'messages': [
          {
            'id': 'm0',
            'conversation_id': 'c0',
            'role': 'assistant',
            'content': 'An earlier reply.',
            'created_at': '2026-12-25T08:00:00Z',
          },
        ],
      });
    }
    if (path == '/api/v1/conversations' && request.method == 'POST') {
      return json({
        'id': 'c1',
        'title': 'New',
        'created_at': '2026-12-26T08:00:00Z',
        'updated_at': '2026-12-26T08:00:00Z',
      }, 201);
    }
    if (path == '/api/v1/auth/me') {
      return json({'id': 'u1', 'username': 'owner', 'display_name': 'Owner'});
    }
    if (path == '/api/v1/preferences') {
      return json({'language': 'en', 'timezone': 'UTC'});
    }
    return json({'items': <Object>[], 'total': 0});
  }
}
