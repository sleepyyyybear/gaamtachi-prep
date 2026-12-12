import '../services/rag_knowledge_service.dart';
import '../services/semantic_safety_net.dart';
import '../services/model_download_service_contract.dart';
import 'device_profile.dart';
import 'local_llm_engine.dart';

class ModelReport {
  final List<String> notes = ['On-device models are unavailable on web'];
}

class LoadedModels {
  const LoadedModels({
    required this.semantic,
    required this.report,
    this.llm,
    this.rag,
  });

  final SemanticSafetyNet semantic;
  final ModelReport report;
  final LocalLlmEngine? llm;
  final RagKnowledgeService? rag;
}

Future<LoadedModels> loadModels({
  bool allowUnpinnedManifest = false,
  DeviceProfile? deviceProfile,
  ModelDownloadCancellation? cancellation,
}) async =>
    LoadedModels(semantic: const NoSemanticSafetyNet(), report: ModelReport());
