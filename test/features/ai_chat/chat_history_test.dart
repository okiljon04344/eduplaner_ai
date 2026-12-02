import 'package:edu_planner_ai/features/ai_chat/models/message_model.dart';
import 'package:edu_planner_ai/features/ai_chat/repositories/chat_repository.dart';
import 'package:flutter_test/flutter_test.dart';

MessageModel msg(String content, MessageRole role,
        {String botId = 'math', bool isLoading = false, bool isError = false}) =>
    MessageModel(
        id: content,
        content: content,
        role: role,
        timestamp: DateTime(2026, 12, 1),
        botId: botId,
        isLoading: isLoading,
        isError: isError);

void main() {
  test('history holds only finished turns of the same bot, oldest first', () {
    final history = ChatRepository.historyFor([
      msg('q1', MessageRole.user),
      msg('a1', MessageRole.assistant),
      msg('other bot', MessageRole.user, botId: 'english'),
      msg('failed', MessageRole.assistant, isError: true),
      msg('', MessageRole.assistant, isLoading: true),
    ], 'math');
    expect(history, [
      {'role': 'user', 'content': 'q1'},
      {'role': 'assistant', 'content': 'a1'},
    ]);
  });

  test('history keeps the last 20 turns and cuts long ones without splitting an emoji', () {
    final many = [for (var i = 0; i < 25; i++) msg('m$i', MessageRole.user)];
    final history = ChatRepository.historyFor(many, 'math');
    expect(history.length, 20);
    expect(history.first['content'], 'm5');
    expect(history.last['content'], 'm24');

    final long = ChatRepository.historyFor([msg('😀' * 1200, MessageRole.user)], 'math').single['content']!;
    expect(long.runes.length, 1000);
    expect(long, '😀' * 1000);
  });
}
