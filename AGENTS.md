# cx 维护指南

## API 约定

- 按业务语义和输入类型确定返回类型。流优先用于统一分页查询的签名，同一列表命令在单页和 `--all` 下都返回表流，`--collect` 收集为表。零行和一行也保留列表语义。脱敏、调试、超时和分页范围不改变结果结构。
- 单对象直接返回 `record`，单个正文或标量直接返回对应类型，无需包装成流或提供 `--collect`。非分页列表可以直接返回表。整体统计返回记录或标量，分组统计返回表。
- 逐条处理的命令分别声明单条与批量输入签名。一对一查询接收记录时返回记录，接收表时按行输出表流。一对多查询即使只接收一条记录也返回列表。批量模式支持的 `--collect` 不改变单条输入的返回类型。
- 公开查询按需复用 `cx/internal/privacy.nu` 的 `output` 或 `stream`。内部调用保留关联所需的字段，在公开输出前统一脱敏。
- 分页优先复用 `cx/internal/net.nu` 的 `pages` 或 `paginate`。按服务端提供的页码、游标或下一页链接推进，保留顺序、循环检测和错误传播。不要在输出第一条之前把整条上游管道赋给变量。确实需要聚合时，仅收集计算所需范围，并在帮助中说明。
- 将请求、离线解析和格式渲染分开。`cx api` 负责获取响应，`cx parse` 只处理输入，业务命令复用解析逻辑并补充上下文。`--raw` 和 `--full` 保留源数据，格式渲染在脱敏之后进行。
- 公开命令声明管道输入和返回类型，覆盖单条、多行和不同输出模式。签名只承诺稳定字段。Nu 的 `oneof<T, nothing>` 允许空值，但仍要求键存在。
- 用中文写帮助。首行简述用途，参数说明写在签名旁，补充可解析的 `@example`。枚举参数使用 `string@[...]` 并在执行时校验。

## 错误定位

- 新增或修改输入校验时，若能可靠定位到安全的调用方输入，给 `error make` 添加 `labels: [{text: '修正提示' span: (metadata $arg).span}]`。用中文说明约束，保留已有 `msg` 和 `CX_*` 分类。参数冲突时分别标注相关值。
- 转换、默认值合并或延迟执行可能丢失位置。需要时在入口保存原始 span，随校验上下文传递，不写入公开结果，不提前消费流。位置不可靠或错误来自远端时，保留无标签的错误。
- Nu 渲染标签时可能展示整行源码。可能暴露会话、Cookie、令牌或个人内容时不要标注。错误文本不得拼接敏感值、原始响应或未脱敏的异常。
- 用合成输入验证标签指向调用处、无标签回退和隐私保护。分阶段改造与验收见 [错误定位改进大纲](TODO-RICH-ERROR.md)。

## 数据与会话

- 会话由 `cx/internal/session.nu` 统一解析。显式 `--session` 优先，仅在值为 `null` 时回退到 `$env.CX_SESSION`。`cx load` 只改变当前环境。请求和重定向使用网络层的 HTTPS 主机校验，避免将 Cookie 转发给第三方。
- 解析结果省略无依据的字段，不拿其他标识或类型填充名称。保留零值、`false` 和有意义的空列表。区分页面原值、补充接口结果和推算值。按明确的业务标识关联记录，避免仅按标题匹配。
- 课程与班级联合匹配。学期以明确字段为准，主页的 `chapterId=0` 表示未指定章节。父章节来源用 `parent_source` 表明，证据不足时省略。
- 卡片按索引读取，保留有标识的空白卡片。只有明确的越界模板才能结束自动遍历。不要用 `studentstudyAjax` 统计卡片，也不要因首卡空白提前结束。普通附件的 `_jobid` 不足以证明它是任务点。任务统计和卡片状态不一致时保留来源与冲突标志。
- 解析 HTML 不执行脚本、不主动加载媒体。未识别的模板、导航外壳和权限错误不能当成成功的空列表。不要推造下载地址、成绩或不可见字段。

## 章节学习

- 公开仓库只提供通用弹题闭包接口。私有答题策略、AI 服务调用、模型配置、密钥和个人题库留在仓库外。示例使用手动输入或返回 `null` 的闭包。
- 未提供闭包时不自动提交。仅处理当前播放器弹题，其他可见题目只提供上下文。提交前核对题面和所有选项，答案无效或题面变化时暂停。
- 过程题库和历史导出共用每题一行的 JSONL 格式。区分候选答案、实际作答和平台公布的正确答案，缺少明确批阅反馈时省略正误标记。

## 验证

从项目根目录运行。使用已注册兼容 `nu_plugin_query` 的 Nu 环境，确认 `query web` 可用。

- `pwsh -File tests/run.ps1` 在临时副本中替换网络请求，运行隔离用例和类型检查。需要 PowerShell 7.3+。按签名验证实际类型、字段和脱敏。列表覆盖零行、一行和多行，流另测 `describe --no-collect`、收集和提前停止，分页另测后续页错误。为解析器添加不含真实用户数据的样本。
- `pwsh -File tests/player.ps1` 用 Chrome 和本地合成页面验证播放器与弹题交互。真实课程的播放和提交会改变学习记录，需另行获得明确授权。
- `nu tests/readonly.nu` 使用本地 `session.json` 做线上只读抽查。`--whole-course` 额外遍历课程卡片。仅在需要且已有授权时运行。查看各项汇总，进程成功退出不代表每个接口都成功。
- 只读按实际行为判断。可使用不修改数据的 POST 查询。避免提交、开始作答、发送已读回执、触发学习进度或运行其他写入操作。
- 不要输出会话、Cookie、令牌、真实姓名、学校、标识、链接、页面源码或个人内容。线上验证只输出计数、布尔值和预定义错误类别。避免开启 `--debug`，不要把原始异常或响应打印到终端。
- 版本、样本覆盖范围和线上验证限制记录在 [测试报告](tests/REPORT.md)。README 只保留必要依赖、重要副作用和简短的常用管道。闭包签名、字段、状态和边界行为写入对应命令的中文帮助。README 不记录迁移过程、临时排查结论或固定的命令数量。

## 参考实现

课程和卡片参考 [FxxkStar](https://github.com/chettoy/FxxkStar) 和 [Chaoxing-PDF-Dumper](https://github.com/Fiatnorm/Chaoxing-PDF-Dumper)。资料目录参考 [chaoxing_mooc_downloader](https://github.com/Cfeat/chaoxing_mooc_downloader)、[chaoxing-downloader](https://github.com/Wxc-creator/chaoxing-downloader) 和 [ChaoXingDownloader](https://github.com/VirtualTowel/ChaoXingDownloader)。教务入口和资源整理参考 [chaoxing-course-helper](https://github.com/SamBUFF/chaoxing-course-helper) 与 [xuexitong-course-downloader](https://github.com/Trahex/xuexitong-course-downloader)。
