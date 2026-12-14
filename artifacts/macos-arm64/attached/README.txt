LINGXI CODE CLI - 企业内网离线版 v2.4.3
========================

系统要求
-----------
macOS 13.0 或更高版本，Apple Silicon 处理器（M1、M2 等）

快速开始
-----------
1. 首次使用需要配置内网大语言模型服务：
   - 编辑 config/opencode.json 文件
   - 将 YOUR_LLM_SERVER:8080/v1 替换为真实的大模型服务地址
   - 将 your-model-name 替换为实际的模型名称（文件中共有两处）
   - 设置接口密钥：取消 lingxicode.sh 中 ENTERPRISE_API_KEY 一行的注释，或修改 config/opencode.json，填入密钥
2. 首次使用需要添加执行权限:
   chmod +x lingxicode.sh bin/opencode bin/rg
3. 若首次运行时系统提示“无法验证开发者”或“无法打开”，在部署目录中执行下面的命令后重试:
   xattr -dr com.apple.quarantine .
4. 在终端中执行 ./lingxicode.sh 启动

从 v1.18.18 版本升级
--------------------
1. 关闭正在运行的 LingxiCode
2. 备份数据目录：将 ~/.local/share/opencode 整个目录复制到其他位置
3. 启动新版本。首次启动时，程序会在后台自动转换原有的会话数据，数据量较大时需要一些时间

注意：转换之后的数据不能再被 1.18.18 打开。如果需要退回 1.18.18，请恢复第 2 步备份的数据目录，并使用旧版本的程序目录。

环境变量说明
--------------------
  OPENCODE_PARSERS_DIR          - 语法解析器目录（默认：同目录下的 parsers/）
  OPENCODE_DISABLE_AUTOUPDATE   - 禁用自动更新（已设为 true）
  OPENCODE_DISABLE_MODELS_FETCH - 禁止联网刷新模型数据（已设为 true）
  OPENCODE_DISABLE_FREE_MODELS - 不显示免费模型（已设为 1）
  OPENCODE_CONFIG_DIR           - 配置目录（指向同目录下的 config/）
  ENTERPRISE_API_KEY            - 内网大模型服务的接口密钥

文件说明
--------------------
bin/opencode           - 主程序
bin/rg                 - 文件搜索工具
parsers/               - 语法高亮使用的解析器文件，必须与主程序一起部署
lingxicode.sh          - 启动脚本
config/opencode.json   - 配置文件，包含模型服务地址、模型名称和接口密钥
config/service.json    - 运行方式设置

日志
--------------------
日志文件的位置：~/.local/share/opencode/log/opencode.log
