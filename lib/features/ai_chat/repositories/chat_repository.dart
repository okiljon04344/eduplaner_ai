import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/functions_service.dart';
import '../../assignments/models/assignment_model.dart';
import '../../timetable/models/class_model.dart';
import '../models/message_model.dart';

/// Data layer for AI tutor chat.
///
/// All AI inference happens server-side via the `chatWithTutor` Cloud Function —
/// the Gemini API key never leaves the Firebase backend.  This class only:
///   - Builds the minimal, privacy-safe payload sent to the function.
///   - Persists messages to Firestore so history survives app restarts.
///   - Loads the last 50 messages on demand (capped to keep read costs low).
///
/// UZ: AI repetitor chati uchun ma'lumotlar qatlami.
///
/// Barcha AI xulosalari server tomonida `chatWithTutor` Cloud Function orqali amalga oshiriladi —
/// Gemini API kaliti Firebase backend'idan hech qachon tashqariga chiqmaydi. Ushbu sinf faqat:
///   - Funksiyaga yuboriladigan minimal, maxfiylik uchun xavfsiz payload'ni tuzadi.
///   - Tarix ilova qayta ishga tushirilganda saqlanib qolishi uchun xabarlarni Firestore'da saqlaydi.
///   - Talab bo'yicha oxirgi 50 ta xabarni yuklaydi (o'qish narxini past ushlab turish uchun cheklangan).
class ChatRepository {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  /// Reference to the messages sub-collection for a given user.
  ///
  /// UZ: Berilgan foydalanuvchi uchun xabarlar quyi kolleksiyasiga havola.
  CollectionReference _msgs(String userId) =>
      _db.collection('ai_chats').doc(userId).collection('messages');

  /// Calls the `chatWithTutor` Cloud Function and returns the AI reply.
  ///
  /// Only anonymous, non-identifying fields leave the device:
  ///   - Assignments: `{subject, dueDate, status, progress}` — no title or
  ///     description (may contain personal notes).
  ///   - Classes: `{subject, dayOfWeek, period}` — no teacher names
  ///     (third-party personal data).
  ///
  /// Throws a localised [Exception] (via [AppStrings]) on error so callers
  /// can surface it directly in the UI without further translation.
  ///
  /// UZ: `chatWithTutor` Cloud Function'ini chaqiradi va AI javobini qaytaradi.
  ///
  /// Qurilmadan faqat anonim, shaxsni aniqlamaydigan maydonlar chiqadi:
  ///   - Topshiriqlar: `{subject, dueDate, status, progress}` — sarlavha yoki tavsif yo'q
  ///     (shaxsiy eslatmalar bo'lishi mumkin).
  ///   - Darslar: `{subject, dayOfWeek, period}` — o'qituvchi ismlari yo'q
  ///     (uchinchi tomon shaxsiy ma'lumotlari).
  ///
  /// Xatolik yuz berganda mahalliylashtirilgan [Exception] ([AppStrings] orqali) tashlaydi,
  /// shunda chaqiruvchilar uni qo'shimcha tarjimasiz to'g'ridan-to'g'ri UI da ko'rsatishi mumkin.
  Future<String> sendMessage({
    required String botId,
    required String userMessage,
    required List<ClassModel> classes,
    required List<AssignmentModel> assignments,
    List<Map<String, String>> history = const [],
  }) async {
    try {
      final callable = FunctionsService.callable('chatWithTutor');
      final result = await callable.call<Map<String, dynamic>>({
        'botId': botId,
        'message': userMessage,
        'language': AppStrings.currentLocale,
        // Earlier turns of this conversation: without them the tutor answers
        // every message as if it were the first.
        // UZ: Shu suhbatning oldingi navbatlari: ularsiz tutor har bir xabarga
        // xuddi birinchisidek javob beradi.
        'history': history,
        // Privacy: only anonymous, non-identifying fields leave the device —
        // no assignment titles/descriptions (may contain personal notes) and
        // no teacher names (third-party personal data). The AI still gets
        // enough context (subject, due date, progress) to give useful advice.
        // UZ: Maxfiylik: qurilmadan faqat anonim, identifikatsiya qilmaydigan maydonlar chiqadi —
        // topshiriq sarlavhalari/tavsiflari yo'q (shaxsiy qaydlar bo'lishi mumkin) va o'qituvchi
        // ismlari yo'q (uchinchi tomon shaxsiy ma'lumotlari). AI baribir foydali maslahat berish
        // uchun yetarli kontekstga (fan, muddat, progress) ega bo'ladi.
        'assignments': assignments.map((a) => {'subject': a.subject, 'dueDate': a.dueDateLabel, 'status': a.status.label, 'progress': a.progress}).toList(),
        'classes': classes.map((c) => {'subject': c.subject, 'dayOfWeek': c.dayOfWeek, 'period': c.period}).toList(),
      });
      final reply = result.data['reply'] as String?;
      if (reply == null || reply.isEmpty) {
        throw Exception(AppStrings.t('err_ai_no_response'));
      }
      return reply;
    } on FirebaseFunctionsException catch (e) {
      debugPrint('chatWithTutor error: ${e.code} ${e.message}');
      final reason = FunctionsService.reasonOf(e);
      if (e.code == 'unauthenticated') {
        throw Exception(AppStrings.t('err_login_required'));
      }
      if (reason == 'ai_temporarily_unavailable' ||
          reason == 'ai_budget_exceeded' ||
          e.code == 'deadline-exceeded' ||
          e.code == 'unavailable' ||
          e.code == 'resource-exhausted') {
        throw Exception(FunctionsService.describeError(e));
      }
      throw Exception(AppStrings.t('err_ai_connection_failed'));
    }
  }

  /// The earlier turns of [botId]'s conversation in the shape `chatWithTutor`
  /// reads: the last [maxHistoryTurns] finished messages, each cut to
  /// [maxHistoryChars] (the server applies the same caps). Typing
  /// placeholders and error bubbles are not part of the conversation.
  ///
  /// UZ: [botId] suhbatining oldingi navbatlari `chatWithTutor` o'qiydigan shaklda:
  /// oxirgi [maxHistoryTurns] ta tugallangan xabar, har biri [maxHistoryChars] gacha
  /// qisqartirilgan (server ham xuddi shu chegaralarni qo'llaydi). Yozish indikatori va
  /// xato pufakchalari suhbatning qismi emas.
  static const maxHistoryTurns = 20;
  static const maxHistoryChars = 1000;
  static List<Map<String, String>> historyFor(List<MessageModel> messages, String botId) {
    final turns = [
      for (final m in messages)
        if (m.botId == botId && !m.isLoading && !m.isError && m.content.trim().isNotEmpty)
          {
            'role': m.role.name,
            // Runes, not code units: a cut must not split an emoji in half.
            // UZ: Kod birliklari emas, runalar: kesish emojini ikkiga bo'lmasligi kerak.
            'content': String.fromCharCodes(m.content.runes.take(maxHistoryChars)),
          },
    ];
    return turns.length <= maxHistoryTurns ? turns : turns.sublist(turns.length - maxHistoryTurns);
  }

  /// Files a report of AI-generated content in `ai_reports` (write-only from
  /// the client; reviewed in the Firebase console). [excerpt] is trimmed to
  /// 1000 chars to match the Firestore rule. Throws on failure so the caller
  /// can tell the user.
  ///
  /// UZ: `ai_reports` ga AI tomonidan yaratilgan kontent to'g'risida hisobot yuboradi (mijozdan
  /// faqat yozish uchun; Firebase konsolida ko'rib chiqiladi). [excerpt] Firestore qoidasiga
  /// mos kelishi uchun 1000 belgigacha qisqartiriladi. Muvaffaqiyatsizlikda xato tashlaydi,
  /// shunda chaqiruvchi foydalanuvchiga xabar berishi mumkin.
  Future<void> reportAiContent({
    required String userId,
    required String kind,
    String? botId,
    String? refId,
    required String excerpt,
  }) {
    final text = excerpt.length > 1000 ? excerpt.substring(0, 1000) : excerpt;
    return _db.collection('ai_reports').add({
      'userId': userId,
      'kind': kind,
      'botId': botId,
      'refId': refId,
      'excerpt': text,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  /// Writes a single [MessageModel] to Firestore.
  ///
  /// Failures are logged with [debugPrint] and swallowed — a failed save
  /// should never crash the chat UI; the message is already shown locally.
  ///
  /// UZ: Bitta [MessageModel] ni Firestore'ga yozadi.
  ///
  /// Xatolar [debugPrint] bilan qayd qilinadi va yutiladi — saqlashdagi nosozlik hech qachon
  /// chat UI sini buzmasligi kerak; xabar allaqachon mahalliy ravishda ko'rsatilgan.
  Future<void> saveMessage(String userId, MessageModel msg) async {
    try {
      await _msgs(userId).doc(msg.id).set(msg.toFirestore());
    } catch (e) {
      debugPrint('Chat save error: $e');
    }
  }

  /// Returns the last 50 messages for [userId] ordered by timestamp.
  ///
  /// Returns an empty list on any error so the chat screen opens cleanly
  /// even without a network connection.
  ///
  /// UZ: [userId] uchun vaqt tamg'asi bo'yicha tartiblangan oxirgi 50 ta xabarni qaytaradi.
  ///
  /// Har qanday xatolikda bo'sh ro'yxat qaytaradi, shuning uchun hatto tarmoq ulanishisiz
  /// ham chat ekrani xatosiz ochiladi.
  Future<List<MessageModel>> loadHistory(String userId) async {
    try {
      final snap = await _msgs(userId).orderBy('timestamp').limitToLast(50).get();
      return snap.docs.map(MessageModel.fromFirestore).toList();
    } catch (_) {
      return [];
    }
  }

  /// Deletes all messages for [userId]. A Firestore batch holds at most 500
  /// writes, so a long history goes in several batches.
  ///
  /// UZ: [userId] uchun barcha xabarlarni o'chiradi. Firestore batch ko'pi bilan 500 ta
  /// yozuvni sig'diradi, shuning uchun uzun tarix bir necha batch'da ketadi.
  Future<void> clearHistory(String userId) async {
    const batchMax = 500;
    final docs = (await _msgs(userId).get()).docs;
    for (var i = 0; i < docs.length; i += batchMax) {
      final batch = _db.batch();
      for (final doc in docs.skip(i).take(batchMax)) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    }
  }
}
