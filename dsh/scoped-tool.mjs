// DSH captures declarations on each model step and looks them up again at dispatch.
// Keep one definition per installation and check the current agent on both paths.
export function includeScopedTool(tools, definition, available) {
  const entries = [definition]
  const empty = []
  const visible = scope => scope === undefined || available(scope)
  return tools.include({
    get: (name, scope) => name === definition.name && visible(scope) ? definition : undefined,
    getAll: scope => visible(scope) ? entries : empty,
  })
}
