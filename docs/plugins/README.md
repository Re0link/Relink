# Relink 插件开发

[简体中文](./README.md) · [English](./README.en.md) · [接口速查](./api-reference.md) · [Relink](../../README.md)

本指南从仓库示例自动生成，适用于 DSH `0.4.0-rc.2`。

## 运行一个离线插件

示例插件提供一个只读操作，查询示例图片的边长。它还注册了一个本地图片服务，下面的查询不需要媒体账号。

在仓库根目录运行以下命令，生成 `relink-creator-demo-1.0.0.tgz`。

```sh
cd dsh/examples/creator-demo
npm pack --ignore-scripts
```

1. 将压缩包传到手机。在「插件」里选择「安装扩展插件」，选择本地插件包，核对包名和来源后安装并启用。
2. 在对话中选择支持工具调用的模型，打开「＋ → 工具箱 → 更多工具」里的「应用设置」。
3. 发送「请调用画室信息插件，查一下离线样图的边长」。在工具调用详情里确认结果包含 `{"pixels":1}`。

## 读懂插件结构

- [package.json](../../dsh/examples/creator-demo/package.json) — 声明包名、模块入口、兼容版本和补丁位置。
- [cordis.patch.yml](../../dsh/examples/creator-demo/cordis.patch.yml) — 将组件插入宿主。复制示例时请同时修改组件 ID 和包名。
- [index.js](../../dsh/examples/creator-demo/index.js) — 声明依赖并注册服务。停用时由宿主清理注册。

```yaml
- insert:
    - id: relink-creator-demo
      name: '@relink/creator-demo'
```

如果只想提供查询操作，入口可以精简为下面这样。示例中的注册代码直接取自插件。

```js
export const name = 'relink-creator-demo'
export const inject = ['relinkCreator']

export function apply(ctx) {
  ctx.effect(()=>ctx.relinkCreator.register({
    id:'studio',name:'画室信息',operations:[{
      id:'size',description:'查询离线画室的图片边长',write:false,
      parameters:{type:'object',properties:{}},
      output:{type:'object',properties:{pixels:{type:'integer'}},required:['pixels']},
      execute:()=>({pixels:1}),
    }],
  }))
}
```

## 确认调用链

下面是模型调用的工具和参数，可以用来对照调用记录。

| 工具 | 参数 |
| --- | --- |
| `relink_list_toolsets` | `{}` |
| `relink_describe_toolset` | `{"toolset_id": "plugin:@relink/creator-demo:studio"}` |
| `relink_call_capability` | `{"capability_id": "plugin:@relink/creator-demo:studio.size", "arguments": {}}` |

查不到操作时，先检查插件是否启用、工具箱开关和包名。修改返回字段时同步更新 output。停用插件后再查询，原能力组应消失。

生成和检查命令见 [API](./api-reference.md#regenerate)。
