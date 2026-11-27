import 'dart:typed_data';

import 'package:flutter/material.dart';

/// A model the main chat can answer with (an OpenRouter id the server
/// lists in `CHAT_MODELS`). All of them read photos.
@immutable
class ChatModelInfo {
  const ChatModelInfo({
    required this.id,
    required this.name,
    required this.family,
    required this.blurb,
    required this.tier,
    this.thinks = true,
  });

  final String id;
  final String name;

  /// GPT, Claude, Gemini, DeepSeek, Grok, Qwen, Kimi, Meta.
  final String family;
  final String blurb;

  /// 1 (lowest cost) … 4 (highest), shown as dots.
  final int tier;

  /// Takes a thinking level.
  final bool thinks;
}

/// The families' marks: a letter on the family's colour.
const chatFamilyColors = <String, Color>{
  'GPT': Color(0xFF0F7B5F),
  'Claude': Color(0xFFC46A3B),
  'Gemini': Color(0xFF3D6FE0),
  'DeepSeek': Color(0xFF4157D8),
  'Grok': Color(0xFF555259),
  'Qwen': Color(0xFF6A4BD6),
  'Kimi': Color(0xFF2B2B2E),
  'Meta': Color(0xFF1366D6),
};

/// Every model the main chat offers, family by family (OpenRouter,
/// November 2026). Keep in step with the server's `CHAT_MODELS`.
const chatModels = <ChatModelInfo>[
  ChatModelInfo(id: 'openai/gpt-6.2-astra', name: 'GPT-6.2 Astra', family: 'GPT', blurb: 'Most capable', tier: 4),
  ChatModelInfo(id: 'openai/gpt-6.2-sol', name: 'GPT-6.2 Sol', family: 'GPT', blurb: 'Balanced', tier: 2),
  ChatModelInfo(id: 'openai/gpt-6-luna', name: 'GPT-6 Luna', family: 'GPT', blurb: 'Fast', tier: 1),
  ChatModelInfo(id: 'anthropic/claude-fable-5.2', name: 'Claude Fable 5.2', family: 'Claude', blurb: 'Most capable', tier: 4),
  ChatModelInfo(id: 'anthropic/claude-opus-5.5', name: 'Claude Opus 5.5', family: 'Claude', blurb: 'Deep reasoning', tier: 3),
  ChatModelInfo(id: 'anthropic/claude-sonnet-5.5', name: 'Claude Sonnet 5.5', family: 'Claude', blurb: 'Balanced', tier: 2),
  ChatModelInfo(id: 'anthropic/claude-haiku-5.5', name: 'Claude Haiku 5.5', family: 'Claude', blurb: 'Fast', tier: 1),
  ChatModelInfo(id: 'google/gemini-4-neon', name: 'Gemini 4 Neon', family: 'Gemini', blurb: 'Most capable', tier: 3),
  ChatModelInfo(id: 'google/gemini-4-hydrogen', name: 'Gemini 4 Hydrogen', family: 'Gemini', blurb: 'Balanced', tier: 2),
  ChatModelInfo(id: 'google/gemini-3.8-flash', name: 'Gemini 3.8 Flash', family: 'Gemini', blurb: 'Fast', tier: 1),
  ChatModelInfo(id: 'deepseek/deepseek-v4.1-flash', name: 'DeepSeek V4.1 Flash', family: 'DeepSeek', blurb: 'Fast', tier: 1),
  ChatModelInfo(id: 'x-ai/grok-4.7', name: 'Grok 4.7', family: 'Grok', blurb: 'Balanced', tier: 2),
  ChatModelInfo(id: 'qwen/qwen4-max', name: 'Qwen4 Max', family: 'Qwen', blurb: 'Balanced', tier: 2),
  ChatModelInfo(id: 'qwen/qwen3.8-flash', name: 'Qwen3.8 Flash', family: 'Qwen', blurb: 'Fast', tier: 1),
  ChatModelInfo(id: 'moonshotai/kimi-k3.1-pro', name: 'Kimi K3.1 Pro', family: 'Kimi', blurb: 'Long answers', tier: 2),
  ChatModelInfo(id: 'meta-llama/llama-4-maverick', name: 'Llama 4 Maverick', family: 'Meta', blurb: 'Open model', tier: 1, thinks: false),
];

const defaultChatModel = 'openai/gpt-6-luna';

ChatModelInfo chatModelById(String id) =>
    chatModels.firstWhere((m) => m.id == id, orElse: () => chatModels.firstWhere((m) => m.id == defaultChatModel));

/// Thinking levels, as the server takes them.
const chatEfforts = ['low', 'medium', 'high'];

String effortLabel(String effort) => switch (effort) {
      'low' => 'Low',
      'medium' => 'Medium',
      _ => 'High',
    };

/// A photo sent with a message.
@immutable
class ChatImage {
  const ChatImage({required this.bytes, required this.mime});
  final Uint8List bytes;

  /// `image/jpeg` | `image/png` | `image/webp`.
  final String mime;
}

/// How one message is answered: the model, thinking, web, a photo.
@immutable
class ChatAsk {
  const ChatAsk({this.model, this.effort, this.web = false, this.image});

  /// Null: the server's default.
  final String? model;
  final String? effort;
  final bool web;
  final ChatImage? image;
}
