# Developing Relink plugins

[简体中文](./README.md) · [English](./README.en.md) · [API reference](./api-reference.md) · [Relink](../../README.en.md)

Generated from the repository example for DSH `0.4.0-rc.2`.

## Run an offline plugin

The example exposes a read-only operation that reports the side length of a sample image. It also registers a local image service. The query below needs no media account.

From the repository root, run these commands to create `relink-creator-demo-1.0.0.tgz`.

```sh
cd dsh/examples/creator-demo
npm pack --ignore-scripts
```

1. Copy the archive to your phone. In Plugins, choose Install extension plugins, select the local archive, review the package name and source, then install and enable it.
2. Choose a model that supports tool calls. Under + → Toolbox → More tools, turn on App settings.
3. Ask “Use the studio plugin to check the side length of the offline sample image.” Check the tool result for `{"pixels":1}`.

## How the bundle works

- [package.json](../../dsh/examples/creator-demo/package.json) — Declares the package name, module entry point, compatible version, and bundle patch.
- [cordis.patch.yml](../../dsh/examples/creator-demo/cordis.patch.yml) — Adds the component to the host. Give a fork its own component ID and package name.
- [index.js](../../dsh/examples/creator-demo/index.js) — Declares dependencies and registers services. The host releases the registrations on disable.

```yaml
- insert:
    - id: relink-creator-demo
      name: '@relink/creator-demo'
```

For a query-only plugin, use this smaller entry point. The registration below comes directly from the example.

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

## Check discovery and invocation

Compare the model’s tool calls against these names and arguments.

| Tool | Arguments |
| --- | --- |
| `relink_list_toolsets` | `{}` |
| `relink_describe_toolset` | `{"toolset_id": "plugin:@relink/creator-demo:studio"}` |
| `relink_call_capability` | `{"capability_id": "plugin:@relink/creator-demo:studio.size", "arguments": {}}` |

If the operation is missing, check the plugin status, toolbox setting, and package name. Keep output in sync with returned fields. Disable the plugin and repeat discovery to confirm its group disappears.

For generation and checks, see [API](./api-reference.md#regenerate).
