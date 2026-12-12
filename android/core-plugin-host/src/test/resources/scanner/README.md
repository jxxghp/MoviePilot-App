# 独立扫码图像夹具

2026-12-12 使用 bwip-js 4.8.0 / BWIPP 离线生成并固定提交；不使用 ZXing writer，运行测试时只读取静态 PNG。expected.tsv 是独立期望清单，EAN/Code128 的前导零必须原样保留。生成工具只存在外置临时目录，不加入 App 运行依赖。图像内容均为无敏感信息的合成文本。

PGM.gz 是同一固定 PNG 离线转出的灰度像素（gzip mtime=0）；运行时测试直接读取像素，不依赖 Android 不提供的桌面 ImageIO。PNG 保留用于人工查看。
