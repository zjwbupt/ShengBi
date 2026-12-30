# 声笔 ShengBi

macOS 本地语音输入法：按住一个键说话，松开后文字出现在光标处。擅长**中英混说**，识别全程在你的 Mac 上完成，录音和文字都不上传。

*Local push-to-talk dictation for macOS with strong Chinese–English code-switching, powered by Qwen3-ASR on Metal.*

![悬浮窗](docs/overlay.png)

## 特点

- 中英混说准确，例如“我们讨论一下 GitHub 上的 Pull Request，然后把 Docker 镜像部署到服务器”
- 边说边预览；长语音自动分段，在 M2 上松手后约 1 秒出字
- 词库：加入人名、产品名、术语，识别更准
- 可以接管键盘上的 🎤 听写键
- 没有账号、没有统计；只有下载模型时联网

## 要求

- Apple 芯片（M1 或更新）的 Mac，macOS 14 以上
- 内存：1.7B 模型建议 16 GB；内存较小可选 0.6B

目前只在一台 M2 MacBook Air（16 GB，macOS 27）上开发和测试过。

## 安装

1. 从 [Releases](https://github.com/zjwbupt/ShengBi/releases/latest) 下载 `ShengBi-1.0.dmg`，打开后把 ShengBi 拖到 Applications
2. 打开 ShengBi。安装包没有经过苹果公证，第一次会被拦下：到 系统设置 → 隐私与安全性，拉到最下面点“**仍要打开**”
3. 选择并下载一个识别模型
4. 允许使用**麦克风**，再到 系统设置 → 隐私与安全性 → **辅助功能** 里打开声笔（用来监听触发键和粘贴文字）

更新版本后，可能需要在“辅助功能”里把声笔删掉重新添加一次。

### 自己编译

先安装 Xcode 命令行工具（`xcode-select --install`）和 `brew install cmake ninja`，然后：

```sh
git clone https://github.com/zjwbupt/ShengBi.git
cd ShengBi
./scripts/build.sh --install    # 首次会下载并编译 llama.cpp，之后安装到 /Applications 并启动
```

## 使用

| 操作 | 效果 |
| --- | --- |
| 按住 🎤（F5）或右 ⌥ 说话，松开 | 上屏 |
| 短按一下触发键 | 免按模式，再按一次上屏（最长 10 分钟） |
| Esc | 取消 |

菜单栏的麦克风图标里可以换触发键、切换模型、编辑词库、找回最近 10 条输入、设置开机启动。

**词库**：一行一个常用词；总是认错的写成 `错词 => 正词`。

如果按 🎤 时系统自带的听写仍然弹出，到 系统设置 → 键盘 → 听写 里把它关掉。

## 模型

<img src="docs/models.png" width="500" alt="选择识别模型">

| | 1.7B · 更准 | 0.6B · 更省 |
| --- | --- | --- |
| 下载 | 2.5 GB | 1.0 GB |
| 使用时内存 | 约 2.5 GB | 约 1.3 GB |
| 错字率 | 4.8% | 9.9% |
| 识别速度（M2） | 约 7 倍实时 | 约 14 倍实时 |

错字率来自 8 段录音的小测试集（合成语音、快语速、噪声、绕口令、歌曲），只适合用来比较这两个模型。

模型是 [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR) 的 8-bit GGUF 版（[1.7B](https://huggingface.co/ggml-org/Qwen3-ASR-1.7B-GGUF)、[0.6B](https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF)）。app 会在 Hugging Face 和 ModelScope 中选较快的源，支持断点续传，核对 SHA256 后才启用。也可以自己下载两个 Q8_0 文件再导入。

## 隐私

- 录音只在内存里处理，不写盘；最近输入只保存在内存里，退出即清空
- 上屏借用剪贴板，0.7 秒后还原，并带有标记让剪贴板历史工具忽略

## 开发

```sh
./scripts/test.sh       # 逻辑测试和下载器测试
./scripts/package.sh    # 打包 DMG 到 build/

# 用 16 kHz 单声道 wav 测试识别
build/ShengBi.app/Contents/MacOS/ShengBi --transcribe a.wav
build/ShengBi.app/Contents/MacOS/ShengBi --simulate a.wav      # 按真实速度模拟，报告延迟
```

模型和词库在 `~/Library/Application Support/ShengBi/`。闲置 15 分钟会自动释放模型占用的内存。

## 许可

代码采用 [MIT 许可证](LICENSE)。第三方组件见 [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt)，模型采用 Apache License 2.0。
