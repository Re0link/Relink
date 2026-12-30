part of 'co_draw.dart';

const coDrawSample = CoDrawBoard('先画了只小猫，你帮它添点什么？', [
  CoDrawStroke(CoDrawTool.pen, Color(0xff2b2b33), 3.2, [
    Offset(0.34, 0.45),
    Offset(0.35, 0.3),
    Offset(0.41, 0.37),
    Offset(0.46, 0.35),
    Offset(0.51, 0.35),
    Offset(0.56, 0.37),
    Offset(0.62, 0.3),
    Offset(0.64, 0.45),
    Offset(0.66, 0.56),
    Offset(0.62, 0.68),
    Offset(0.54, 0.72),
    Offset(0.45, 0.72),
    Offset(0.36, 0.68),
    Offset(0.32, 0.56),
    Offset(0.34, 0.45),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xff2b2b33), 2.8, [
    Offset(0.4, 0.52),
    Offset(0.425, 0.495),
    Offset(0.45, 0.52),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xff2b2b33), 2.8, [
    Offset(0.53, 0.52),
    Offset(0.555, 0.495),
    Offset(0.58, 0.52),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xff2b2b33), 2.4, [
    Offset(0.465, 0.575),
    Offset(0.48, 0.595),
    Offset(0.495, 0.578),
    Offset(0.51, 0.595),
    Offset(0.525, 0.575),
  ]),
  CoDrawStroke(CoDrawTool.highlight, Color(0xfff79a9a), 9, [
    Offset(0.37, 0.57),
    Offset(0.4, 0.575),
  ]),
  CoDrawStroke(CoDrawTool.highlight, Color(0xfff79a9a), 9, [
    Offset(0.58, 0.575),
    Offset(0.61, 0.57),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xff6e6e78), 1.9, [
    Offset(0.29, 0.54),
    Offset(0.34, 0.55),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xff6e6e78), 1.9, [
    Offset(0.29, 0.59),
    Offset(0.34, 0.585),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xff6e6e78), 1.9, [
    Offset(0.64, 0.55),
    Offset(0.69, 0.54),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xff6e6e78), 1.9, [
    Offset(0.64, 0.585),
    Offset(0.69, 0.59),
  ]),
  CoDrawStroke(CoDrawTool.pen, Color(0xfff2ae4b), 3.4, [
    Offset(0.2, 0.18),
    Offset(0.15, 0.22),
    Offset(0.15, 0.29),
    Offset(0.2, 0.34),
    Offset(0.25, 0.32),
    Offset(0.21, 0.28),
    Offset(0.21, 0.22),
    Offset(0.24, 0.18),
  ]),
]);

const _demoReplies = [
  CoDrawBoard('嘻嘻好可爱！我给你添颗小红心和两颗小星星～', [
    CoDrawStroke(CoDrawTool.pen, Color(0xffe86b5b), 3.4, [
      Offset(0.77, 0.29),
      Offset(0.73, 0.23),
      Offset(0.69, 0.25),
      Offset(0.69, 0.31),
      Offset(0.77, 0.39),
      Offset(0.85, 0.31),
      Offset(0.85, 0.25),
      Offset(0.81, 0.23),
      Offset(0.77, 0.29),
    ]),
    CoDrawStroke(CoDrawTool.pen, Color(0xfff2ae4b), 2.6, [
      Offset(0.24, 0.72),
      Offset(0.24, 0.8),
    ]),
    CoDrawStroke(CoDrawTool.pen, Color(0xfff2ae4b), 2.6, [
      Offset(0.2, 0.76),
      Offset(0.28, 0.76),
    ]),
    CoDrawStroke(CoDrawTool.pen, Color(0xff79a8f6), 2.6, [
      Offset(0.79, 0.66),
      Offset(0.79, 0.73),
    ]),
    CoDrawStroke(CoDrawTool.pen, Color(0xff79a8f6), 2.6, [
      Offset(0.76, 0.695),
      Offset(0.82, 0.695),
    ]),
    CoDrawStroke(CoDrawTool.highlight, Color(0xff9cc6ff), 8.5, [
      Offset(0.24, 0.84),
      Offset(0.35, 0.81),
      Offset(0.47, 0.85),
      Offset(0.6, 0.81),
      Offset(0.74, 0.84),
    ]),
  ]),
  CoDrawBoard('再给小猫系一条暖呼呼的小围巾，冬天不怕冷啦', [
    CoDrawStroke(CoDrawTool.highlight, Color(0xfff59e7a), 10.5, [
      Offset(0.38, 0.73),
      Offset(0.48, 0.75),
      Offset(0.59, 0.73),
    ]),
    CoDrawStroke(CoDrawTool.highlight, Color(0xfff59e7a), 9, [
      Offset(0.55, 0.74),
      Offset(0.58, 0.82),
      Offset(0.56, 0.86),
    ]),
    CoDrawStroke(CoDrawTool.pen, Color(0xff9b82e8), 2.6, [
      Offset(0.82, 0.45),
      Offset(0.82, 0.55),
      Offset(0.79, 0.56),
      Offset(0.78, 0.54),
      Offset(0.82, 0.53),
    ]),
  ]),
];

CoDrawRelay coDrawDemoRelay() {
  var round = 0;
  return (_, _, _) async => _demoReplies[round++ % _demoReplies.length];
}
