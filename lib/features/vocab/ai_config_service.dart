import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 本地保存的大模型接口配置（不进 Git）
class AiConfig {
  final String baseUrl;
  final String apiKey;
  final String model;

  const AiConfig({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
  });

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      model.trim().isNotEmpty;

  AiConfig copyWith({
    String? baseUrl,
    String? apiKey,
    String? model,
  }) {
    return AiConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
    );
  }
}

class AiConfigNotifier extends Notifier<AiConfig> {
  static const String _keyBaseUrl = 'ai_config_base_url';
  static const String _keyApiKey = 'ai_config_api_key';
  static const String _keyModel = 'ai_config_model';

  /// 默认填入通用端点示例，用户可在界面随时修改
  static const String defaultBaseUrl = 'https://api.deepseek.com/v1';
  static const String defaultModel = 'deepseek-chat';

  @override
  AiConfig build() {
    _load();
    return const AiConfig(
      baseUrl: defaultBaseUrl,
      apiKey: '',
      model: defaultModel,
    );
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final baseUrl = prefs.getString(_keyBaseUrl) ?? defaultBaseUrl;
    final apiKey = prefs.getString(_keyApiKey) ?? '';
    final model = prefs.getString(_keyModel) ?? defaultModel;

    state = AiConfig(
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
    );
  }

  Future<void> save({
    required String baseUrl,
    required String apiKey,
    required String model,
  }) async {
    final cleanedUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final cleanedKey = apiKey.trim();
    final cleanedModel = model.trim();

    state = AiConfig(
      baseUrl: cleanedUrl,
      apiKey: cleanedKey,
      model: cleanedModel,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyBaseUrl, cleanedUrl);
    await prefs.setString(_keyApiKey, cleanedKey);
    await prefs.setString(_keyModel, cleanedModel);
  }
}

final aiConfigProvider = NotifierProvider<AiConfigNotifier, AiConfig>(
  AiConfigNotifier.new,
);