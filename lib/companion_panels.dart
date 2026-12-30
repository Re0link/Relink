part of 'chat.dart';

Widget _segment(List<String> labels, int selected, ValueChanged<int> choose) =>
    SizedBox(
      width: 204,
      height: 44,
      child: SettingsSegment<int>(
        options: const [0, 1],
        label: (i) => labels[i],
        value: selected,
        onChanged: (i) {
          if (i == selected) return;
          TouchCue.segment.play();
          choose(i);
        },
      ),
    );

class _Devices extends StatefulWidget {
  const _Devices(this.stage);
  final _CompanionStage stage;
  @override
  State<_Devices> createState() => _DevicesState();
}

class _DevicesState extends State<_Devices> {
  bool phone = true;
  @override
  Widget build(BuildContext context) {
    final stage = widget.stage,
        role = stage.role,
        chat = stage.chat,
        c = CompanionColors(context);
    final title = phone ? '操控手机' : '操控电脑';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            color: c.surface,
            border: Border.all(width: .75, color: c.soft),
          ),
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: c.ring().copyWith(
                  borderRadius: BorderRadius.circular(18),
                ),
                child: companionIcon(
                  phone ? 'phoneDevice' : 'monitor',
                  24,
                  c.fg,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                uiLabel(context, title),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                ),
              ),
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Text(
                  uiLabel(context, phone
                      ? '通过 Shizuku 授权后，让${role.name}在当前手机上协助处理日常操作。'
                      : '连接你的电脑或独立云主机，让${role.name}在桌面协助处理任务。'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, height: 1.5, color: c.muted),
                ),
              ),
              const SizedBox(height: 16),
              _segment(const ['操控手机', '操控电脑'], phone ? 0 : 1, (i) {
                setState(() => phone = i == 0);
              }),
            ],
          ),
        ),
        const SizedBox(height: 18),
        companionSection(context, '当前配置'),
        if (phone)
          RolePhoneSettings(chat: chat, name: role.name)
        else
          companionGroup(context, [
            companionRow('连接我的电脑', '暂未开放', null),
            CloudConnectionRow(chat, role.name),
          ]),
      ],
    );
  }
}
