import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_model_picker.dart';
import 'dsh_models.dart';
import 'dsh_remote.dart';

final mediaCatalogProvider = FutureProvider.autoDispose
    .family<ModelJson, DshRemote>(
      (ref, host) => host.mediaCatalog(),
      name: 'mediaCatalog',
      retry: (_, _) => null,
    );

final modelCatalogProvider = FutureProvider.autoDispose
    .family<ModelJson, DshRemote>(
      (ref, host) => host.modelCatalog(),
      name: 'modelCatalog',
      retry: (_, _) => null,
    );

final _modelPreferencesProvider = FutureProvider.autoDispose
    .family<ModelJson, DshRemote>(
      (ref, host) => host.describeSettings(),
      name: 'modelPreferences',
      retry: (_, _) => null,
    );

final availableModelsProvider = Provider.autoDispose.family((
  ref,
  DshRemote host,
) {
  return ref
      .watch(modelCatalogProvider(host))
      .whenData(DshModels.availableModels);
}, name: 'availableModels');

final modelSettingsProvider = FutureProvider.autoDispose
    .family<DshModels, DshRemote>(
      (ref, host) {
        return DshModels.load(
          host,
          catalog: ref.watch(modelCatalogProvider(host).future),
          settings: ref.watch(_modelPreferencesProvider(host).future),
        );
      },
      name: 'modelSettings',
      retry: (_, _) => null,
    );

final chatModelCatalogProvider = FutureProvider.autoDispose
    .family<ChatModelCatalog, DshRemote>(
      (ref, host) => ChatModelCatalog.fromRequests(
        ref.watch(modelCatalogProvider(host).future),
        ref.watch(_modelPreferencesProvider(host).future),
      ),
      name: 'chatModelCatalog',
      retry: (_, _) => null,
    );

Future<ChatModelCatalog> readFreshChatModelCatalog(
  ProviderContainer container,
  DshRemote host,
) {
  if (container.read(modelCatalogProvider(host)).isLoading) {
    return container.read(chatModelCatalogProvider(host).future);
  }
  return ChatModelCatalog.fromRequests(
    host.modelCatalog(),
    container.read(_modelPreferencesProvider(host).future),
  );
}

void refreshModelSettings(ProviderContainer container, DshRemote host) {
  container.invalidate(modelCatalogProvider(host));
  container.invalidate(_modelPreferencesProvider(host));
}
