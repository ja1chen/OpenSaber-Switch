# Open Saber Switch 接手规则

先读 HANDOFF.zh-CN.md。当前游戏主线为0.3.8-controls；native发布基线为0.3.4-audio1，两者版本号不可混淆。

1. canonical在game/adapter与game/tools/compose.py等生成补丁。不要修改game/upstream固定基线，也不要把生成工程的编辑误当已进入源补丁。
2. 使用tools/build.py的portable入口；旧packaging脚本的CLI仍硬绑旧版本，仅可复用被新入口明确调用的低层函数。
3. 原始中文OTF必须在最终PCK，不能只验证编辑器字体；完整字体在第二源码ZIP。
4. 只改GDScript/资源时优先复用原0.3.8 NRO程序段。任何原生重建必须检查Noise、CSG、FreeType、TextServerAdvanced等资源所需模块。
5. test必须检查RESULT JSON及failures，不只看退出码。桌面测试不是Switch模拟，不代表GPU、音频、六轴或性能已经通过。
6. NSP Builder4当前HOME失败2009-0011，不能标可用。不得自动改设备安全配置、获取密钥或安装程序。公开测试数据不是设备密钥，也不产生可安装的认证包。
7. 启动诊断在work-in-progress，必须独立版本；第二阶段IO/EGL提案未应用。先收集真实阶段证据，不把诊断当提速。
8. 不新增角度评分、不把虚拟位移记为真实挥臂距离；L/R立即归位、A确认B取消、Y三模式、暂停独占底部说明保持用户约定。
9. 不打包未获授权的第三方音乐、用户日志/账号资料、keys、真实NSP未知残留或内部工作记录。
10. 本地环境与软件安装由用户决定。本交接本身不授权接手工具修改安全策略或连接设备。
