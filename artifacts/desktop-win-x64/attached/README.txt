LINGXI CODE 桌面版 - 企业内网离线版 v2.4.3
==========================================

快速开始
--------
1. 新建一个文件夹，把压缩包解压到这个文件夹中。
2. 首次使用需要配置内网大语言模型服务：
   - 用文本编辑器打开 config\opencode.json
   - 将 YOUR_LLM_SERVER:8080/v1 替换为真实的大模型服务地址
   - 将 your-model-name 替换为实际的模型名称（文件中共有两处）
   - 将 sk-your-key-here 替换为接口密钥
   - 保存文件
3. 双击 LingxiCode.exe 启动。

首次启动前请注意
----------------
会话记录等数据保存在 %USERPROFILE%\.local\share\opencode，与 LingxiCode 命令行版共用同一个数据目录。

如果这台电脑上还在使用 1.18.18 版本的 LingxiCode 命令行版，请先备份这个目录。
桌面版首次启动时，会在后台自动转换原有的会话数据。转换之后的数据不能再被 1.18.18 打开；
如果需要退回 1.18.18，请恢复备份的数据目录，并使用旧版本的程序目录。

目录说明
--------
LingxiCode.exe         桌面版应用，双击启动
config\                配置目录，见下文
resources\             应用自身的文件，不需要修改
README.txt             本说明文件

配置目录
--------
config\opencode.json   配置文件，包含模型服务地址、模型名称和接口密钥

首次启动后，配置目录中会多出一个 config\service.json 文件。它是程序自动生成的，
其中保存的是后台服务的访问密码，用于本机访问后台服务时的身份验证。它不是接口密钥，
只在本机有效，不需要修改。

请注意：不要把命令行版的 config\service.json 复制到这里。命令行版的这个文件用来关闭
后台服务，复制过来会使桌面版的后台服务被关闭。

以后需要添加代理、命令、技能、插件时，把它们放在配置目录下对应的子目录中，然后重新启动应用即可，
不需要修改配置文件：
  config\agent\      代理定义
  config\agents\     评审类子代理
  config\command\    斜杠命令
  config\skills\     技能
  config\context\    上下文资料
  config\plugins\    插件

运行方式
--------
- 关闭窗口即退出应用。退出时后台服务随之停止，不会在后台留下进程。
- 设置中的“Keep running in the background”一项默认关闭。打开后，关闭窗口时应用会留在后台，
  会话、终端等会继续运行。
- 首次启动时，应用会在“文档”文件夹中创建一个名为“默认项目”的文件夹。
- 后台服务使用本机端口 28896，只供本机访问。

运行环境的设置
--------------
桌面版不需要设置环境变量。命令行版通过启动脚本 lingxicode.bat 设置的各项内容
（配置目录、语法解析器目录、文件搜索工具的位置，以及禁止自动更新、禁止联网获取
模型列表等），桌面版在每次启动时由程序自动完成。

数据与日志
----------
会话记录等数据：      %USERPROFILE%\.local\share\opencode
桌面版自身的设置：    %APPDATA%\ai.lingxicode.desktop
命令行程序的日志：    %USERPROFILE%\.local\share\opencode\log\opencode.log
桌面版的日志：        %APPDATA%\ai.lingxicode.desktop\logs

与命令行版同时安装
------------------
桌面版可以和 LingxiCode 命令行版安装在同一台电脑上。两者各自使用自己的配置文件，互不影响。
