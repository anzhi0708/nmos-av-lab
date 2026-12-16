# NMOS Studio 便携版（Windows 11 x64）

完整解压后双击 studio.exe。移动时请带上整个文件夹，包括 data、DLL、ffmpeg.exe 和 studio.portable。无需设置 PATH。请先退出旧版 Studio，避免端口被占用。

发送和预览测试图使用包内的 FFmpeg 和 libmpv。电脑和手机连上同一个可信局域网后，保持 Network 中的自动发现模式即可。

Studio 优先连接可用的局域网 Registry，也会检查本机默认端口。找不到时会启动同目录的 nmos-cpp-registry.exe。顶部出现 Registry connected (bundled) 表示正在使用自带服务。不需要另开 Registry 窗口。手动模式只使用指定地址。

自带服务使用所选网卡的 TCP 3212、3213，自动发现使用 UDP 5353。仅在可信网络上允许 Studio 通信。若热点过滤组播，可在 Display 手动填写电脑的局域网 IP 和端口 3212。网络切换后 Studio 会重新查找服务。关闭 Studio 或改用手动模式会关闭它启动的 Registry，其他依赖此服务的设备也需要重新连接。已有的外部 Registry 不受影响。

设置和设备身份按 Windows 用户保存，方便不同电脑拥有各自的设备编号。换电脑后，使用本地视频的信号源需要重新选择视频文件。压缩包不含个人设置和视频。

## 重新构建

开发机准备 Flutter、Visual Studio C++ x64 工具和静态版 Gyan FFmpeg，保留原始 bin、LICENSE、README.txt 目录结构。关闭 Studio，在仓库根目录用 PowerShell 运行

    .\scripts\build_portable.ps1 -FfmpegPath 'D:\tools\ffmpeg\bin\ffmpeg.exe'

FFmpeg 已在开发机 PATH 上时可省略参数。脚本自动查找 Conan 2 缓存中唯一的 nmos-cpp x64 Release 包，也可用 -RegistryPackage 指定包含 bin/Release、licenses 和 conaninfo.txt 的包根目录。已有最新 Release 时可加 -SkipBuild。产物位于 build/portable 下的时间戳目录。对外发布前请核对原生组件许可和对应源码交付要求。
