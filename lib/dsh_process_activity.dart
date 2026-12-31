import 'dart:async';

import 'dsh_process_icons.dart';
import 'rich_message.dart';
import 'sticker_message.dart';

// A live group can emit several titles between frames. Keep only the latest
// candidate and never restart the hold time on another fragment.
class DshLiveTitle<T> {
  DshLiveTitle(
    this.value,
    this.onElapsed, {
    this.minimum = const Duration(milliseconds: 150),
  });

  final Duration minimum;
  final void Function() onElapsed;
  T value;
  late T _latest;
  bool _active = false;
  Timer? _timer;

  bool update(T next, {required bool active}) {
    final starting = active && !_active;
    final ended = !active && _active;
    _active = active;
    _latest = next;
    if (!active) {
      _timer?.cancel();
      _timer = null;
      final changed = ended || value != next;
      value = next;
      return changed;
    }
    if (_timer != null || (!starting && value == next)) return false;
    value = next;
    _timer = Timer(minimum, _flush);
    return true;
  }

  void _flush() {
    _timer = null;
    if (value != _latest && update(_latest, active: true)) onElapsed();
  }

  void dispose() => _timer?.cancel();
}

typedef ProcessActivity = ({String label, ProcessGlyph glyph});

ProcessActivity processToolActivity(String name) {
  final normalized = name.toLowerCase();
  const functionPrefix = 'functions.';
  final id = normalized.startsWith(functionPrefix)
      ? normalized.substring(functionPrefix.length)
      : normalized;
  return switch (id) {
    'read' || 'read_file' => (label: '读取文件', glyph: ProcessGlyph.file),
    'list_files' ||
    'working_directory' => (label: '查看目录', glyph: ProcessGlyph.folder),
    'glob' ||
    'grep' ||
    'file_search' => (label: '搜索文件', glyph: ProcessGlyph.search),
    'read_image' => (label: '查看图片', glyph: ProcessGlyph.image),
    stickerSearchTool => (label: '搜索表情包', glyph: ProcessGlyph.image),
    'relink_publish_space' => (label: '发布空间', glyph: ProcessGlyph.folder),
    'relink_files' => (label: '制作与交付文件', glyph: ProcessGlyph.folder),
    'relink_portrait' => (label: '管理角色形象', glyph: ProcessGlyph.image),
    'relink_resources' => (label: '查看资源库', glyph: ProcessGlyph.folder),
    'relink_choices' => (label: '准备对话卡片', glyph: ProcessGlyph.choices),
    richCardTool => (label: '互动卡片', glyph: ProcessGlyph.code),
    'memory_write' => (label: '更新记忆', glyph: ProcessGlyph.memory),
    'list_services' => (label: '查看生成服务', glyph: ProcessGlyph.tool),
    'generate_video' => (label: '生成视频', glyph: ProcessGlyph.image),
    'generate_speech' => (label: '合成语音', glyph: ProcessGlyph.message),
    'generate_image' ||
    'image_gen' => (label: '生成图片', glyph: ProcessGlyph.image),
    'write' || 'write_file' => (label: '写入文件', glyph: ProcessGlyph.write),
    'edit' ||
    'edit_file' ||
    'apply_patch' => (label: '编辑文件', glyph: ProcessGlyph.edit),
    'bash' ||
    'pwsh' ||
    'shell_command' ||
    'exec_command' ||
    'run_command' ||
    'terminal' => (label: '运行命令', glyph: ProcessGlyph.terminal),
    'write_stdin' => (label: '与终端交互', glyph: ProcessGlyph.terminal),
    'cua_run_code' => (label: '执行操控脚本', glyph: ProcessGlyph.code),
    'cua' => (label: '操作界面', glyph: ProcessGlyph.pointer),
    'run_code' ||
    'code_interpreter' => (label: '执行代码', glyph: ProcessGlyph.code),
    'job_list' || 'job_output' => (label: '查看任务', glyph: ProcessGlyph.jobs),
    'job_kill' => (label: '停止任务', glyph: ProcessGlyph.jobs),
    'web_search' ||
    'web.run' ||
    'eleckoi_web_search' ||
    'eleckoi_native_web_search_bridge' => (
      label: '搜索网页',
      glyph: ProcessGlyph.webSearch,
    ),
    'web_fetch' => (label: '读取网页', glyph: ProcessGlyph.file),
    'browser' || 'computer_use' => (label: '操作界面', glyph: ProcessGlyph.browser),
    'update_plan' || 'todo_write' => (label: '更新计划', glyph: ProcessGlyph.plan),
    'create_goal' => (label: '设定目标', glyph: ProcessGlyph.plan),
    'update_goal' => (label: '更新目标', glyph: ProcessGlyph.plan),
    'get_goal' => (label: '查看目标', glyph: ProcessGlyph.plan),
    'ask_user_question' ||
    'request_user_input' => (label: '询问用户', glyph: ProcessGlyph.question),
    'request_permissions' => (label: '请求权限', glyph: ProcessGlyph.question),
    'subagent' || 'subagent_fork' => (label: '委派任务', glyph: ProcessGlyph.team),
    'send_message' => (label: '发送协作消息', glyph: ProcessGlyph.team),
    'interrupt_agent' => (label: '停止协作者', glyph: ProcessGlyph.team),
    'list_agents' => (label: '查看协作者', glyph: ProcessGlyph.team),
    'schedule_create' => (label: '创建定时任务', glyph: ProcessGlyph.calendar),
    'schedule_edit' => (label: '编辑定时任务', glyph: ProcessGlyph.calendar),
    'schedule_list' ||
    'schedule_view' => (label: '查看定时任务', glyph: ProcessGlyph.calendar),
    'list_mcp_resources' || 'list_mcp_resource_templates' => (
      label: '查看资源列表',
      glyph: ProcessGlyph.folder,
    ),
    'read_mcp_resource' => (label: '读取资源', glyph: ProcessGlyph.file),
    'request_plugin_install' => (label: '请求安装插件', glyph: ProcessGlyph.tool),
    'plugin_manager' => (label: '管理插件', glyph: ProcessGlyph.tool),
    'plugin_market' => (label: '查找插件', glyph: ProcessGlyph.search),
    'cordis_inspect' => (label: '查询插件接口', glyph: ProcessGlyph.book),
    'list_available_plugins_to_install' => (
      label: '查找插件',
      glyph: ProcessGlyph.tool,
    ),
    'skill' => (label: '读取技能', glyph: ProcessGlyph.book),
    'workflow' => (label: '运行工作流', glyph: ProcessGlyph.plan),
    'relink_open_connector' => (label: '打开 MCP 连接器', glyph: ProcessGlyph.tool),
    'relink_list_toolsets' ||
    'eleckoi_list_toolsets' => (label: '查看创作能力', glyph: ProcessGlyph.folder),
    'relink_describe_toolset' ||
    'eleckoi_describe_toolset' => (label: '查看操作说明', glyph: ProcessGlyph.book),
    'relink_call_capability' ||
    'eleckoi_call_capability' => (label: '调用创作工具', glyph: ProcessGlyph.tool),
    'eleckoi_glob_setting_files' ||
    'eleckoi_grep_setting_files' => (label: '搜索设定', glyph: ProcessGlyph.search),
    'eleckoi_read_setting_files' => (label: '查阅设定', glyph: ProcessGlyph.book),
    'eleckoi_create_setting_file' => (label: '新建设定', glyph: ProcessGlyph.write),
    'eleckoi_apply_setting_patch' ||
    'eleckoi_update_setting_file' => (label: '编辑设定', glyph: ProcessGlyph.edit),
    'eleckoi_delete_setting_file' => (label: '删除设定', glyph: ProcessGlyph.edit),
    'eleckoi_move_setting_file' => (label: '移动设定', glyph: ProcessGlyph.folder),
    'eleckoi_glob_variables' ||
    'eleckoi_grep_variables' => (label: '搜索变量', glyph: ProcessGlyph.search),
    'eleckoi_read_variables' => (label: '读取变量', glyph: ProcessGlyph.state),
    'eleckoi_apply_variable_patch' => (
      label: '更新变量',
      glyph: ProcessGlyph.state,
    ),
    'update_roleplay_plan' => (label: '更新剧情计划', glyph: ProcessGlyph.plan),
    'roleplay_reply' ||
    'eleckoi_roleplay_reply' => (label: '组织角色回复', glyph: ProcessGlyph.message),
    _ when id.startsWith('terminal_') => (
      label: '与终端交互',
      glyph: ProcessGlyph.terminal,
    ),
    _ when id.startsWith('subagent_') => (
      label: '处理协作任务',
      glyph: ProcessGlyph.team,
    ),
    _ when id.endsWith('_inspect') => (
      label: '检查内容',
      glyph: ProcessGlyph.search,
    ),
    _ when id.contains('memory') => (label: '查阅记忆', glyph: ProcessGlyph.memory),
    _
        when id.contains('lore') ||
            id.contains('world_book') ||
            id.contains('worldbook') =>
      (label: '翻阅世界书', glyph: ProcessGlyph.book),
    _
        when id.contains('setting') &&
            (id.contains('read') || id.contains('search')) =>
      (label: '查阅设定', glyph: ProcessGlyph.book),
    _
        when id.contains('state') ||
            id.contains('variable') ||
            id.contains('emotion') =>
      (label: '处理状态', glyph: ProcessGlyph.state),
    _ => (label: name.isEmpty ? '调用工具' : name, glyph: ProcessGlyph.tool),
  };
}

final _packageId = RegExp(r'^[a-zA-Z][\w]*(?:\.[\w]+){2,}$');

String _appAction(String verb, Object? target) {
  final name = target is String ? target.trim() : '';
  if (name.isEmpty || name.length >= 64 || _packageId.hasMatch(name)) {
    return '${verb}应用';
  }
  return '$verb「$name」';
}

ProcessActivity _movement(Map params, {required bool scroll}) {
  num? difference(String axis) {
    if (scroll) {
      final value = params['deltaLines$axis'];
      return value == null
          ? 0
          : value is num
          ? -value
          : null;
    }
    final from = params['from$axis'];
    final to = params['to$axis'];
    return from is num && to is num ? to - from : null;
  }

  final x = difference('X');
  final y = difference('Y');
  final verb = scroll ? '滚动' : '滑动';
  if (x == null || y == null || (x == 0 && y == 0)) {
    return (label: '${verb}界面', glyph: ProcessGlyph.scroll);
  }
  if (x.abs() > y.abs()) {
    return (
      label: x > 0 ? '向右$verb' : '向左$verb',
      glyph: x > 0 ? ProcessGlyph.right : ProcessGlyph.left,
    );
  }
  return (
    label: y > 0 ? '向下$verb' : '向上$verb',
    glyph: y > 0 ? ProcessGlyph.down : ProcessGlyph.up,
  );
}

ProcessActivity processCuaActivity(Map<String, Object?>? args) {
  final params = args?['params'];
  final p = params is Map ? params : const {};
  final method = args?['method'];
  final ms = p['holdMs'];
  return switch (method) {
    'findApps' => (
      label: _appAction('查找', p['query']),
      glyph: ProcessGlyph.search,
    ),
    'getCapabilities' => (label: '检查操控能力', glyph: ProcessGlyph.sliders),
    'getApp' => (
      label: _appAction('打开', p['selector']),
      glyph: ProcessGlyph.openApp,
    ),
    'listApps' => (label: '查看运行中的应用', glyph: ProcessGlyph.apps),
    'listWindows' => (label: '查看应用窗口', glyph: ProcessGlyph.windows),
    'getState' => (label: '读取界面内容', glyph: ProcessGlyph.scan),
    'screenshot' => (label: '截取屏幕', glyph: ProcessGlyph.camera),
    'click' when ms is num && ms > 0 => (
      label: '长按屏幕 ${ms / 1000} 秒',
      glyph: ProcessGlyph.hold,
    ),
    'click' => (label: '点击屏幕', glyph: ProcessGlyph.tap),
    'invoke' => (label: '点击控件', glyph: ProcessGlyph.pointer),
    'drag' || 'scroll' => _movement(p, scroll: method == 'scroll'),
    'typeText' => (label: '输入文字', glyph: ProcessGlyph.keyboard),
    'setValue' => (label: '替换输入框内容', glyph: ProcessGlyph.edit),
    'pressKey' => switch (p['key']) {
      'Back' => (label: '返回上一页', glyph: ProcessGlyph.left),
      'Backspace' => (label: '按退格键', glyph: ProcessGlyph.key),
      'Space' => (label: '按空格键', glyph: ProcessGlyph.key),
      'ArrowLeft' => (label: '按左方向键', glyph: ProcessGlyph.key),
      'ArrowRight' => (label: '按右方向键', glyph: ProcessGlyph.key),
      final String key when key.isNotEmpty && key.length <= 16 => (
        label: '按下「$key」',
        glyph: ProcessGlyph.key,
      ),
      _ => (label: '按键', glyph: ProcessGlyph.key),
    },
    final String id when id.isNotEmpty => (
      label: id,
      glyph: ProcessGlyph.pointer,
    ),
    _ => processToolActivity('cua'),
  };
}
