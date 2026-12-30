import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'chat_state.dart';
import 'dsh_remote.dart';
import 'plugins.dart' show toolboxConnectors, toolboxPhoneControl;
import 'toolbox_sheet.dart';

Future<void> showConversationToolbox(BuildContext context, ChatState chat) {
  final role = chat.activeRole;
  final work = chat.workMode;
  final sessionId = chat.current?.dshSession;
  final model = chat.modelSelection;
  return showToolboxSheet(
    context,
    (scroll) => ValueListenableBuilder(
      valueListenable: chat.dshStatus,
      builder: (context, status, _) {
        final remote = chat.dshConnection;
        if (remote == null) {
          return ToolboxStatus(
            scroll,
            status == DshHostStatus.starting ? '正在连接' : '暂时无法连接',
          );
        }
        final String id;
        try {
          id = chat.roleIdFor(role, bindStore: true);
        } on DshRemoteError {
          return ToolboxStatus(scroll, '请连接该角色的工作区');
        }
        Future<void> save(String key, bool enabled) => remote.setToolGroup(
          key,
          enabled,
          work: work,
          roleId: id,
          modelSelection: model,
        );
        return ToolboxSheet(
          key: ValueKey((remote, id, work, model)),
          toolsDisabled: chat.toolsDisabled,
          scroll: scroll,
          work: work,
          load: () => remote.toolboxSettings(
            modelSelection: model,
            work: work,
            roleId: id,
            sessionId: sessionId,
          ),
          catalog: () => remote.toolboxCatalog(
            sessionId,
            modelSelection: model,
            roleId: id,
            work: work,
          ),
          save: save,
          connectors: (toggle) => toolboxConnectors(remote, toggle),
          phone:
              kReleaseMode ||
                  !identical(remote, chat.localDshConnection) ||
                  role.isEmpty
              ? null
              : (builder, setup) =>
                    toolboxPhoneControl(remote, id, builder, setup),
        );
      },
    ),
    work: work,
  );
}
