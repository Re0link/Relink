import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart' hide MenuAnchor;

import 'chat_beauty.dart';
import 'chat_display.dart';
import 'chat_state.dart' show ReplyAction;
import 'font_library.dart';
import 'chat_mist.dart';
import 'chat_wallpaper_contrast.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'dsh_chat.dart' show MessageReaction;
import 'message_reaction.dart';
import 'message_menu.dart';
import 'message_quote.dart';
import 'role_catalog.dart';
import 'role_photo.dart';
import 'user_profile.dart';

Color? replyRevealColor(BuildContext context) {
  final style = ChatBeautyScope.of(context, BeautyPart.replyBubble);
  if (style.surface == null && WallpaperMist.of(context)) return null;
  final fill = style.bubbleFill(context, user: false);
  return fill.a == 1 ? fill : null;
}

const companionMessageGap = 11.0;
const messageAvatarGap = 8.0;

class MessageReplyActions extends StatelessWidget {
  const MessageReplyActions({
    super.key,
    this.copy,
    this.isSticker = false,
    this.editable = true,
    this.retry,
    this.opening = false,
    this.busy = false,
    this.voice,
    this.reply,
    this.text = '',
    this.time,
  });
  final ReplyMenu? reply;
  final String text;
  final DateTime? time;

  Future<void> _more(BuildContext context) async {
    final target = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject();
    final bounds =
        target.localToGlobal(Offset.zero, ancestor: overlay) & target.size;
    final date = time?.toLocal();
    final menu = reply!;
    final selected = await showAnchoredMenu(
      context,
      bounds,
      [
        if (!busy && (isSticker || text.isNotEmpty))
          MenuAction(
            'reply_branch',
            '在新聊天中创建分支',
            () => menu.run(context, ReplyAction.branch, text),
          ),
        if (!busy && editable && !isSticker && text.isNotEmpty)
          MenuAction(
            'pencil',
            '编辑消息',
            () => menu.run(context, ReplyAction.edit, text),
          ),
        if (menu.readUsage != null)
          MenuAction('token_usage', '用量', () => menu.showUsage(context)),
        if (!busy)
          MenuAction(
            'trash',
            '删除消息',
            () => menu.run(context, ReplyAction.delete, text),
            destructive: true,
          ),
      ],
      title: date == null
          ? null
          : '${date.month}月${date.day}日  ${formatMessageTime(date, clockOnly: true)}',
    );
    if (context.mounted) selected?.run();
  }

  final bool isSticker, editable;
  final bool opening, busy;
  final VoidCallback? copy, retry;
  final Widget? voice;

  static const copyIcon = ('reply_copy', 16.0);
  static const retryIcon = ('reply_retry', 16.5);
  static const readIcon = ('reply_read_aloud', 17.0);
  static const moreIcon = ('reply_more', 16.0);

  static Color iconTint(BuildContext context) {
    if (WallpaperMist.of(context)) return context.foreground;
    return context.dark ? const Color(0xffacaeb4) : const Color(0xff86888d);
  }

  @override
  Widget build(BuildContext context) {
    final tint = iconTint(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(tint, copyIcon, isSticker ? '复制图片' : '复制回复', copy),
        // Cached replies paint before the session attaches. Keep the same slots
        // and hit boxes when the callbacks arrive, without a second history pass.
        button(tint, retryIcon, '重新生成', opening || busy ? null : retry),
        ?voice,
        Builder(
          builder: (context) => button(
            tint,
            moreIcon,
            '更多消息操作',
            reply == null || busy && reply!.readUsage == null
                ? null
                : () => _more(context),
          ),
        ),
      ],
    );
  }

  static Widget button(
    Color tint,
    (String, double) icon,
    String label,
    VoidCallback? action, {
    Widget Function(bool, Color)? glyphBuilder,
  }) => RoundAction(
    icon.$1,
    label,
    action,
    glyphBuilder: glyphBuilder,
    style: RoundStyle.reply,
    hitSize: 34,
    iconSize: icon.$2,
    tint: action == null ? tint.withValues(alpha: tint.a * .38) : tint,
  );
}

double _messageFontSize(ChatDisplay display, bool mini) =>
    mini ? math.max(12.5, display.fontSize - 1.5) : display.fontSize;

TextStyle messageTextStyle(
  BuildContext context,
  ChatDisplay display, {
  bool mini = false,
  bool? user,
  bool companion = false,
}) => TextStyle(
  color: user == null || !(user || display.bubbles || companion)
      ? context.foreground
      : ChatBeautyScope.of(
          context,
          user ? BeautyPart.userBubble : BeautyPart.replyBubble,
        ).bubbleForeground(context, user: user),
  fontFamily: MessageFonts.of(context, user: user == true),
  fontSize: _messageFontSize(display, mini),
  height: display.lineHeight,
  letterSpacing: display.letterSpacing,
);

class MessageTimeAnchor extends StatelessWidget {
  const MessageTimeAnchor(this.time, {super.key, this.companion = false});

  final DateTime time;
  final bool companion;

  @override
  Widget build(BuildContext context) => Padding(
    padding: companion
        ? const EdgeInsets.only(top: 17, bottom: 2)
        : const EdgeInsets.only(top: 6, bottom: 18),
    child: ChatWallpaperTimeColors.timestamp(
      context,
      label: formatMessageTime(time),
      style: TextStyle(
        fontFamily: 'RelinkTimeDigits',
        fontSize: 12,
        fontWeight: FontWeight.w400,
        letterSpacing: 0,
        height: 15 / 12,
        color: context.dark ? const Color(0xff98989f) : const Color(0xff787880),
      ),
    ),
  );
}

TextStyle messageTimeAnchorStyle(BuildContext context) => _clockStyle(
  context,
  11.5,
).copyWith(fontWeight: FontWeight.w500, letterSpacing: .115);

TextStyle _clockStyle(BuildContext context, double size) => TextStyle(
  color: context.subtle,
  fontSize: size,
  height: 15 / size,
  fontFeatures: const [FontFeature.tabularFigures()],
);

double messageAvatarSize(ChatDisplay display, {bool mini = false}) =>
    mini ? (display.avatarSize * .85).roundToDouble() : display.avatarSize;

class SelectableMessage extends StatefulWidget {
  const SelectableMessage({super.key, this.onTap, required this.child});

  final VoidCallback? onTap;

  final Widget child;

  @override
  State<SelectableMessage> createState() => _SelectableMessageState();
}

class _SelectableMessageState extends State<SelectableMessage> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _focus,
    builder: (_, child) => TapRegion(
      groupId: SelectableRegion,
      enabled: _focus.hasPrimaryFocus,
      onTapOutside: (_) => _focus.unfocus(),
      child: child!,
    ),
    child: SelectionArea(
      focusNode: _focus,
      child: widget.onTap == null
          ? widget.child
          : GestureDetector(onTap: widget.onTap, child: widget.child),
    ),
  );
}

class MessageFrame extends StatelessWidget {
  const MessageFrame({
    super.key,
    required this.display,
    required this.role,
    this.rolePhoto,
    required this.user,
    required this.body,
    this.media,
    this.process,
    this.hasBody = true,
    this.actions,
    this.onTap,
    this.menu,
    this.reaction,
    this.quote,
    this.time,
    this.timeAnchor,
    this.mini = false,
    this.showHeading = true,
    this.flatBody = false,
    this.useBubbleWidth = false,
    this.bodyHasTail = false,
    this.bubblePadding,
    this.detachedHeading = false,
    this.companion = false,
    this.firstInTimeline = false,
  });

  final ChatDisplay display;
  final ChatRole role;
  final ValueListenable<RolePhoto?>? rolePhoto;
  final bool user, mini, firstInTimeline;
  final bool showHeading, flatBody, detachedHeading, companion;
  final bool bodyHasTail, useBubbleWidth;
  final Widget body;
  final Widget? media, process;
  final bool hasBody;
  final Widget? actions;
  final VoidCallback? onTap;
  final MessageMenu? menu;
  final ValueListenable<MessageReaction?>? reaction;
  final MessageQuote? quote;
  final DateTime? time;
  final Widget? timeAnchor;
  final EdgeInsetsGeometry? bubblePadding;

  @override
  Widget build(BuildContext context) {
    final profile = user && (display.names || display.showAvatars)
        ? UserProfileScope.of(context)
        : null;
    final name = user
        ? profile?.displayName ?? UserProfile.defaultDisplayName
        : role.name;
    final side = user ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final social = display.social;
    final avatarSize = messageAvatarSize(display, mini: mini);
    final showAvatar =
        display.showAvatars &&
        (!companion || social) &&
        (companion || showHeading);
    final frame = showAvatar
        ? ChatBeautyScope.of(context, BeautyPart.frame)
        : BeautyStyle.noFrame;
    final avatar = showAvatar
        ? BeautyAvatar(
            style: frame,
            size: avatarSize,
            child: RoleAvatar(
              name: name,
              size: avatarSize,
              shape: display.shape,
              image: user ? null : role.image,
              photo: user ? null : rolePhoto,
              imageProvider: profile?.image,
              showBorder: false,
            ),
          )
        : null;
    final nickname = showHeading && display.names && name.isNotEmpty
        ? Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: companion ? context.secondaryText : context.foreground,
              fontSize: social
                  ? 11.5
                  : user
                  ? 12.5
                  : 13.5,
              fontWeight: FontWeight.w500,
            ),
          )
        : null;
    final showTime =
        time != null &&
        display.timeMode == MessageTimeMode.inline &&
        (companion || showHeading);
    final clock = showTime
        ? ChatWallpaperTimeColors.withTimeColor(
            context,
            (color) => Text(
              companion
                  ? formatMessageTime(time!, clockOnly: true)
                  : formatAssistantTime(time!),
              key: ValueKey(
                companion ? 'message-time-outer' : 'message-time-heading',
              ),
              style: _clockStyle(context, 10.5).copyWith(color: color),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          )
        : null;
    final caption = companion || clock == null
        ? nickname
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: side,
            children: [?nickname, clock],
          );
    // Keep the same bubble while only the process is visible. Tool and clock
    // updates stay inside the disclosure, independent of streamed text.
    final inlineProcess =
        !user && !companion && !flatBody && display.bubbles && process != null;
    final outsideProcess = inlineProcess || process == null
        ? null
        : !hasBody && menu != null
        ? menu!.wrap(process!)
        : process;
    final themedBubble =
        inlineProcess ||
        (hasBody && !flatBody && (user || companion || display.bubbles));
    final look = themedBubble
        ? ChatBeautyScope.of(
            context,
            user ? BeautyPart.userBubble : BeautyPart.replyBubble,
          )
        : BeautyStyle.standard;
    final wallpaperFill =
        themedBubble && look.surface == null && WallpaperMist.of(context);
    final pointed =
        themedBubble &&
        look.image == null &&
        companion &&
        display.bubbleShape == BubbleShape.tail;
    // The avatar fixes the first line's height. No extra text measurement on
    // scroll or append. Only the configured line spacing affects the inset.
    final lineBox = themedBubble && companion
        ? (MediaQuery.textScalerOf(
                    context,
                  ).scale(_messageFontSize(display, mini)) *
                  display.lineHeight)
              .ceilToDouble()
        : 0.0;
    Widget? bubble;
    BorderRadius? replyCorners;
    if (!hasBody && !inlineProcess) {
      bubble = null;
    } else if (flatBody) {
      bubble = body;
    } else if (themedBubble) {
      final fill = look.image != null
          ? Colors.transparent
          : look.bubbleFill(context, user: user, wallpaper: wallpaperFill);
      final corners = look.bubbleCorners(
        shape: display.bubbleShape,
        companion: companion,
        social: social,
        user: user,
      );
      replyCorners = corners;
      final horizontal = companion
          ? (user ? 15.0 : 15.75)
          : social
          ? 14.0
          : 15.0;
      final vertical = pointed
          ? ((avatarSize - lineBox) / 2).clamp(0.0, 10.0)
          : companion
          ? (user ? 11.0 : 11.75)
          : user
          ? 10.0
          : (social ? 11.0 : 12.0);
      final padding =
          bubblePadding ??
          EdgeInsets.fromLTRB(
            horizontal,
            inlineProcess ? 6 : vertical,
            horizontal,
            hasBody ? vertical : 6,
          );
      final content = Padding(
        key: const ValueKey('message-bubble-content'),
        padding: pointed ? padding.add(BubbleTailClipper.inset(user)) : padding,
        child: inlineProcess
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [process!, if (hasBody) body],
              )
            : companion
            ? Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                heightFactor: 1,
                child: lineBox > avatarSize
                    ? DefaultTextHeightBehavior(
                        textHeightBehavior: const TextHeightBehavior(
                          applyHeightToFirstAscent: false,
                          applyHeightToLastDescent: false,
                        ),
                        child: body,
                      )
                    : body,
              )
            : body,
      );
      // The shared long press target needs no Material layer per row.
      if (companion && onTap == null) {
        bubble = DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: corners,
            border: look.bubbleBorder(context),
          ),
          child: content,
        );
      } else {
        bubble = Material(
          color: fill,
          borderRadius: corners,
          child: InkWell(
            onTap: onTap,

            borderRadius: corners,
            overlayColor:
                display.timeMode == MessageTimeMode.smart && time != null
                ? const WidgetStatePropertyAll(Colors.transparent)
                : null,
            child: content,
          ),
        );
      }
      bubble = look.artwork(bubble);
      if (pointed) {
        bubble = ClipPath(
          clipper: BubbleTailClipper(user, firstLineHeight: avatarSize),
          child: bubble,
        );
      }
    } else {
      bubble = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,

        child: body,
      );
    }
    if (companion && bubble != null) {
      bubble = ConstrainedBox(
        constraints: BoxConstraints(minHeight: avatarSize),
        child: bubble,
      );
    }
    if (bubble != null && menu != null) bubble = menu!.wrap(bubble);
    Widget? attachments = media == null
        ? null
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,

            child: menu?.wrap(media!) ?? media,
          );
    if (quote case final original?) {
      final reply = bubble ?? attachments;
      if (reply != null) {
        final pair = SentMessageQuote(
          original,
          wallpaper: WallpaperMist.of(context),
          corners: replyCorners,
          tail: pointed
              ? BubbleTailClipper(user, firstLineHeight: avatarSize)
              : null,
          child: reply,
        );
        if (bubble != null) {
          bubble = pair;
        } else {
          attachments = pair;
        }
      }
    }
    if (user && reaction != null) {
      if (bubble != null) {
        bubble = MessageReactionAnchor(reaction!, child: bubble);
      } else if (attachments != null) {
        attachments = MessageReactionAnchor(reaction!, child: attachments);
      }
    }
    final Widget layout;
    if (social) {
      final gap = pointed || bodyHasTail ? 6.0 : messageAvatarGap;
      final nameAbove =
          companion && themedBubble && caption != null && attachments == null;
      final outer = companion && clock != null
          ? Padding(padding: const EdgeInsets.only(bottom: 2), child: clock)
          : null;
      Widget besideTime(Widget content) => outer == null
          ? content
          : Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 6,
              children: [
                if (user) outer,
                Flexible(child: content),
                if (!user) outer,
              ],
            );
      final nearInset = companion ? messageHorizontalInset : 0.0;
      final avatarInset = display.showAvatars ? avatarSize + gap : 0.0;
      final gutter = outer == null ? avatarSize + nearInset + gap : 22.0;
      final row = Row(
        mainAxisAlignment: user
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          if (!user && display.showAvatars)
            avatar != null && detachedHeading
                ? SizedBox(
                    width: avatarSize,
                    height: 1,
                    child: OverflowBox(
                      minHeight: avatarSize,
                      maxHeight: avatarSize,
                      alignment: Alignment.topCenter,
                      child: avatar,
                    ),
                  )
                : avatar ?? SizedBox(width: avatarSize),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: side,
              children: [
                if (caption != null && !nameAbove)
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: !companion && !user ? 2 : 0,
                      end: !companion && user ? 2 : 0,
                      bottom: companion ? 2 : 4,
                    ),
                    child: caption,
                  ),
                ?outsideProcess,
                if (attachments != null)
                  bubble == null ? besideTime(attachments) : attachments,
                if (attachments != null && bubble != null)
                  const SizedBox(height: 6),
                if (bubble != null) besideTime(bubble),
                if (actions != null)
                  Transform.translate(
                    offset: const Offset(-6, 0),
                    child: actions,
                  ),
              ],
            ),
          ),
          if (user && display.showAvatars && (avatar != null || companion))
            avatar ?? SizedBox(width: avatarSize),
        ],
      );
      layout = Padding(
        padding: EdgeInsetsDirectional.only(
          start: user ? gutter : nearInset,
          top: companion && (!firstInTimeline || timeAnchor != null)
              ? companionMessageGap
              : 0,
          end: user ? nearInset : gutter,
        ),
        child: nameAbove
            ? Column(
                crossAxisAlignment: side,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: user ? 0 : avatarInset,
                      end: user ? avatarInset : 0,
                    ),
                    child: caption,
                  ),
                  row,
                ],
              )
            : row,
      );
    } else if (companion) {
      final align = user ? Alignment.centerRight : Alignment.centerLeft;
      layout = Padding(
        padding: EdgeInsets.fromLTRB(
          messageHorizontalInset,
          firstInTimeline && timeAnchor == null ? 0 : 11,
          messageHorizontalInset,
          0,
        ),
        child: FractionallySizedBox(
          widthFactor: .84,
          alignment: align,
          child: Column(
            crossAxisAlignment: side,
            mainAxisSize: MainAxisSize.min,
            children: [?caption, ?process, ?attachments, ?bubble, ?actions],
          ),
        ),
      );
    } else {
      final edge = user
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart;
      layout = Column(
        crossAxisAlignment: user ? side : CrossAxisAlignment.stretch,
        spacing: flatBody ? (user ? 6 : 1) : 8,
        children: [
          if (avatar != null || caption != null)
            Row(
              mainAxisAlignment: user
                  ? MainAxisAlignment.end
                  : MainAxisAlignment.start,
              spacing: user ? 8 : 10,
              children: [
                if (user && caption != null) Flexible(child: caption),
                if (avatar != null) avatar,
                if (!user && caption != null) Flexible(child: caption),
              ],
            ),
          ?outsideProcess,
          if (attachments != null) attachments,
          if (bubble != null)
            if (user || themedBubble || (useBubbleWidth && display.bubbles))
              FractionallySizedBox(
                widthFactor: .84,
                alignment: edge,
                child: Align(alignment: edge, child: bubble),
              )
            else
              bubble,
          if (actions != null) actions!,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [timeAnchor ?? const SizedBox.shrink(), layout],
    );
  }
}
