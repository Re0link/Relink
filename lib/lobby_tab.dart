import 'package:flutter/widgets.dart' show Notification;

class OpenLobbyTab extends Notification {
  const OpenLobbyTab(this.tab);
  final LobbyTab tab;
}

class LobbyTab {
  const LobbyTab._(this.name, this.label, this.icon) : spaceId = null;
  const LobbyTab.space(String id, this.label, this.icon)
    : name = 'space:$id',
      spaceId = id;

  static const messages = LobbyTab._('messages', '消息', 'messages');
  static const characters = LobbyTab._('characters', '联系人', 'characters');
  static const community = LobbyTab._('community', '社区', 'community');
  static const library = LobbyTab._('library', '资源库', 'library');
  static const models = LobbyTab._('models', '模型', 'models');
  static const plugins = LobbyTab._('plugins', '插件', 'plugins');
  static const connectors = LobbyTab._('connectors', '连接器', 'connectors');
  static const createSpace = LobbyTab._('createSpace', '创建空间', 'home');
  static const values = [messages, characters, community, library, models];
  static const defaults = [...values, plugins, connectors, createSpace];

  final String name, label, icon;
  final String? spaceId;
}
