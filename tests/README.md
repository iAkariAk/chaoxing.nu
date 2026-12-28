# 测试指南

从项目根目录运行。已验证 Nu 0.118.0，需注册兼容的 `nu_plugin_query` 并确认 `query web` 可用。

## 本地测试

```nu
nu tests/bench.nu                            # 隔离副本中的合成性能基准，不访问网络
nu tests/run.nu                              # 会话、契约和全部离线用例
nu tests/run.nu --suite errors --filter retry # 按模块和名称筛选
nu tests/run.nu --shuffle                    # 打乱业务用例顺序
nu tests/run.nu --contracts                  # 仅检查公开命令契约
nu tests/mutate.nu                           # 验证重试判断的断言能否检出故障
nu tests/player.nu                           # Chrome 和 Playwright CLI
```

`--suite` 填 `cases/` 下不带扩展名的文件名。`--filter` 按名称片段匹配，忽略大小写。筛选仍检查契约，跳过独立会话测试。无匹配时返回非零退出码。

离线测试在临时副本中清除继承的 `CX_*` 变量、替换网络传输层并拦截扫码登录和文件下载。运行前检查所有 Nu 业务模块中的直接 HTTP、`curl` 和 `wget` 调用，未做系统级断网。浏览器测试使用合成页面和静音 WAV，未验证真实视频解码。

## 添加用例

- 新命令在 `contracts/commands.nuon` 登记返回类型，在 `cases/commands.nu` 添加基本用例。
- 边界用例放入对应的 `cases/*.nu`，使用全局唯一的名称和成功时返回 `true` 的无参闭包。布尔断言用 `expect-flag 字段名 实际值 预期值`。新模块需在 `offline.nu` 中引入并加入 `$suites`。
- 传输与播放器模拟分别放在 `fixtures/transport.nu` 和 `fixtures/player.nu`。合成 HTML 放在 `fixtures/samples/`。身份字段使用 `sandbox.nu` 中的占位符，同次运行共享随机值。不要写入真实会话、个人内容或签名链接。
- 新增变异时指定唯一源码片段、目标用例和预期布尔值。基线通过后，只有目标用例的 `retryable` 断言按预期翻转且其余用例通过，才计为检出。

## 线上只读抽查

仅在获得授权后使用本地 `session.json` 运行 `nu tests/readonly.nu`。`--whole-course` 会遍历整门课的卡片。逐项查看汇总，退出码不能代表所有接口都成功。遵守[线上验证限制](../AGENTS.md#验证)。
