const profileDependencies = new Set([
  '@deepseek-ai/dsh-app-boot',
  '@deepseek-ai/dsh-base',
  '@deepseek-ai/dsh-cmdline',
  '@deepseek-ai/dsh-home-paths',
  '@deepseek-ai/dsh-http-proxy',
  '@deepseek-ai/dsh-launch-environment',
  '@deepseek-ai/dsh-official-bundles',
])

module.exports = {
  hooks: {
    readPackage(pkg) {
      // Only the official Cordis preset YAML is consumed. The mobile Host
      // declares the plugins it mounts explicitly, without the Office stack.
      if (pkg.name === '@deepseek-ai/dsh-sdk-preset') pkg.dependencies = {}
      if (pkg.name === '@deepseek-ai/dsh') {
        pkg.dependencies = Object.fromEntries(Object.entries(pkg.dependencies)
          .filter(([name]) => profileDependencies.has(name)))
      }
      return pkg
    },
  },
}
