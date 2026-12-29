# Nook 官网

[中文](https://bbzzo0.github.io/Nook/) · [English](https://bbzzo0.github.io/Nook/en/)

在项目根目录用 Node.js 22 或更新版本运行。无需安装 npm 依赖。

```sh
node Website/build.mjs
node Website/check.mjs
python3 -m http.server 8000 --bind 127.0.0.1 --directory build/site
```

在浏览器打开 [本地首页](http://127.0.0.1:8000/) 和 [英文页](http://127.0.0.1:8000/en/)。编辑模板或资源后，重新运行构建和检查。提交到 main 时，[Pages 工作流](../.github/workflows/pages.yml)只发布生成的 build/site 目录。

- 两种语言的文案和下载版本在 [build.mjs](build.mjs) 维护。发布新版本后，同步更新版本号、根目录的两份 README 和下载校验链接。预览版直接指向对应的版本标签。
- 演示使用虚构数据，不播放音频，不读取设备、文件、剪贴板或会话。点「复制文字」会把示例文字写入剪贴板。页面从 GitHub 的公开仓库接口读取 Star 数，接口不可用时自动隐藏数字。
- [分享封面](assets/nook-social.png)同时用于官网和 GitHub。替换仓库分享图时，需在 GitHub 设置的 Social preview 中另行上传。山景为生成的示意图，封面面板使用项目原生控件和示例数据。
