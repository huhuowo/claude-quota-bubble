# 额度气泡 claude-quota-bubble

[简体中文](./README.md) · [English](./README.en.md)

在 Windows 桌面角落放一个小角色，随时看 **Claude 套餐的额度还剩多少**，Claude Code 需要你批准、或者一轮回复做完时，她会冒个气泡提醒你。

> 个人制作，不是 Anthropic 的官方产品，与 Anthropic 没有关联。

![七种表情](docs/expressions.png)

## 能做什么

- **看额度**：点角色弹出气泡，显示 5 小时 / 7 天额度的剩余百分比、几点重置；默认每 5 分钟自动刷新一次（刚用过 Claude Code、数据还新时就不重复去问）
- **戳她聊天**：气泡开着时再点角色，她就说一句；连着戳会换一套「被连戳」的台词
- **提醒**：Claude Code 要你批准操作时冒琥珀色气泡，一轮回复结束时冒绿色气泡，各配一声提示音
- **陪聊**：隔一阵子说一句（被点、深夜、额度紧张、周末……分场景挑），语录可以在设置里直接改
- **两种摆法**：放在桌面任何位置，或者只待在 Claude 桌面版窗口里、跟着它走
- **会变脸**：自带一套 Claude 娘，七种表情（平时 / 被戳 / 开心 / 看额度 / 紧张 / 见底 / 犯困）随状态切换；也可以换成你自己的立绘和音效
- **安静**：不读凭据、不读对话、不直接联网；额度来自你电脑上的 Claude Code 自己

## 安装

需要 Windows 10 / 11，已用 Pro / Max 套餐登录的 Claude Code。

1. 在 [Releases](../../releases) 下载 zip，完整解压
2. 双击 `安装额度气泡.cmd`
3. 右键角色 → **设置…** 可以调大小、换角色、改声音和语录

停用：双击 `停用额度气泡.cmd`。安装和停用只会改动 `~/.claude/settings.json` 里属于本项目的那几项，改之前会备份。

## 立绘

自带的 Claude 娘七表情由 GPT Image 2.5 生成：先画一张待机图，其余六张都在它上面只改脸和手，所以切换时头和衣服不跳。角色形象参考了网上流传的 Claude 娘同人设定（橙色卷发、雏菊发饰），图是重新生成的；如果你是相关原作者并希望撤下，请开 issue。想换成自己的角色，在 **设置 → 角色与表情** 里用一张图新建，再给各个状态换图即可（透明背景 PNG 最好）。

## 制作

| | |
| :- | :- |
| 制作 | Claude Opus 5.5 |
| 立绘与图标 | GPT Image 2.5 |
| 语录与界面设计 | Gemini（`gemini-4-neon`） |
| 代码与安全复审 | GPT（`gpt-6.2-sol`） |
| 体验与视觉复审 | Gemini（`gemini-4-neon`） |
| 审核 | human |

交互参考了 [GPT-Niang](https://github.com/T7moris/GPT-Niang) 与 [DeepSeek-Balance-Whale-Widget](https://github.com/MeteorNOX/DeepSeek-Balance-Whale-Widget)，代码为重新编写。内置音效由 `tools/make-sounds.py` 合成。

## 许可

代码用 [MIT](LICENSE)。`app/characters/` 里的立绘和 `app/icons/`、`docs/` 里的图片不在 MIT 授权范围内，只供本项目使用，请勿单独拿去商用或二次分发。「Claude」是 Anthropic 的商标，这里只用来说明这个工具是给谁用的。
