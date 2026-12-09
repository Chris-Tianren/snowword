# <img src=".github/assets/snowword-wordmark-light.svg#gh-light-mode-only" width="440" alt="字化雪 · SnowWord"> <img src=".github/assets/snowword-wordmark-dark.svg#gh-dark-mode-only" width="440" alt="字化雪 · SnowWord">

[English](README.md) · **简体中文**

你的城市下雪了吗？你怀念冬天的雪，还是正盼着第一场雪？

打开 SnowWord，让你的 Mac 桌面下场雪吧。打下一个名字、一句想说的话，或者就打个「雪」。按下回车，看它慢慢在桌面上凝成雪字。

[下载 SnowWord（适用于搭载 Apple 芯片的 Mac）](https://github.com/Chris-Tianren/snowword/releases/latest)

## 玩一场桌面上的雪

- **敲碎雪字。** 在同一块雪字上轻敲一下，会出现一道细裂纹。再敲一下，裂纹会加深。第三下，敲中的笔画就会碎落。
- **划下一笔。** 按住雪字拖一下，切下来的部分会掉下去。想让剩下的雪字一起落下，就点玻璃上的小锤子。
- **扫一把雪。** 落下来的雪会积在磨砂玻璃上。沿着玻璃边缘扫一把，雪就会从圆圆的边上滚下去。

还可以什么都不做，看雪慢慢落。想收起输入框时，按 Esc 就好。草稿会留着，下次点雪花还能接着写。

## 在雪原里写字

从雪花菜单选择「进入雪原」。按住鼠标拖动即可在雪地上写字，也可以启用摄像头，捏合拇指和食指落笔，张开手掌扫过笔迹来擦除。摄像头画面在本机处理。按 Esc 返回桌面雪景。

## 在 Mac 上运行

SnowWord 免费使用，运行时可以离线。支持 macOS 13 或更新版本。

从源码构建需要 Swift 5.10 或更新版本。把项目下载到本机，在项目目录里运行：

```sh
./scripts/build-app.sh
open "dist/SnowWord.app"
```

第一次打开时，桌面会飘起雪，`SnowWord` 几个字会慢慢显出来。试着把它们敲落，输入框就会出现。也可以从菜单栏的雪花图标关闭降雪、清扫积雪或退出。

## 请我喝杯咖啡

如果你喜欢这场桌面上的雪，可以在菜单栏雪花图标下的 **About** 里请我喝杯咖啡。 [爱发电](https://ifdian.net/a/tianrenzhang) · [Ko-fi](https://ko-fi.com/tianrenzhang)

源代码使用 [MIT 许可证](LICENSE)。随附的 Caveat 字体使用 [SIL Open Font License 1.1](Sources/WordsIntoSnow/Resources/Fonts/OFL-Caveat.txt)。

[开发与发布说明](DEVELOPMENT.md)
