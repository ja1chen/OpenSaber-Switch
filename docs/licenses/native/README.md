# 原生依赖的版权与许可

本目录保留 Godot NX、Switch 运行库、编译器运行库及图形组件的第三方声明，不改变这些组件的许可证。项目自有代码的许可由仓库根目录声明确定，不能从本目录任一第三方许可证推定。

## 当前源码与范围

- Godot NX 固定提交及项目 overlay 由 `native/source-locks/godot-nx.json` 管理。`godot/LICENSE.txt`、`godot/COPYRIGHT.txt` 保留上游完整声明，包含一些未启用的模块；它们不是最终二进制的逐对象清单。
- 当前图形栈为 Mesa Switch 26.2.4，固定提交及补丁见 `native/source-locks/mesa-switch.json`。`mesa26/license.rst` 和 `mesa26/licenses/` 是该提交的上游许可说明及许可文本，包含源码树中不同组件使用的条款；保留 GPL 文本不表示当前游戏链接了 GPL 组件。
- `mesa/` 对应原先的 Mesa 20.1.0-rc3 与 devkitPro 补丁，只保留其原始版权材料，不作为 Mesa 26 的完整声明。Mesa 26 各编译组件的逐文件版权仍需结合实际链接来源补齐，尤其不能仅凭通用 MIT 文本宣称完成审核。
- `SOURCES.json` 中的 `installed_packages` 记录原声明集合的包来源；它不是当前构建环境的实时清单。当前引擎、Mesa 锁定信息及构建配方是重建输入的权威位置。
- FreeType、PNG、zlib、Mbed TLS、HarfBuzz、Graphite、ICU 等由 Godot 内置源码构建。已有 `godot/bundled/` 及 Godot 总版权声明应同时保留，不用系统安装包的许可冒充内置版本。

## 声明位置与许可选择

| 组件 | 声明位置与说明 |
| --- | --- |
| libnx | `libnx/`；根许可及逐文件补充声明。 |
| ENet、Ogg/Vorbis、WebP、Wslay、PCRE2 | `portlibs/`；保留各自版权、许可及 WebP 专利声明。 |
| Zstandard | `portlibs/zstd-LICENSE.txt`；采用其双许可证中的 BSD 选项。 |
| FreeType | `common/FTL.txt` 与 `godot/bundled/freetype/`；采用 FreeType License 选项并保留署名。 |
| newlib | `newlib/`；多许可证版权文件、AArch64 和 devkitPro 补充声明。 |
| GCC/libstdc++ 运行库 | `gcc-runtime/`、`common/`；GPLv3 与 GCC Runtime Library Exception 3.1 必须一并保留，例外的适用仍有编译条件。 |
| libdrm_nouveau、Theora、miniupnpc | 保守保留的旧链接输入声明；不能据文件存在断言当前程序使用了它们。 |

编译器、Meson、CMake、FFmpeg、FontTools 等构建工具的安装不等于其程序代码被链接进 NRO。反过来，静态链接也不免除所纳入运行库的版权义务。源文件许可证、链接输入和最终保留对象应分别核实。

## 必须保留的署名与源文件

This software uses Godot Engine and FreeType. This software is based in part on the work of the Independent JPEG Group.

This product includes software developed by the University of California, Berkeley and its contributors. No endorsement by any upstream author is implied.

Godot 内置 CA 证书集合的原始文件保存在 `godot/bundled/certs/ca-bundle.crt`，适用 MPL-2.0，文本见 `godot/COPYRIGHT.txt`。该文件属于需要保留的依赖源文件，不是用户凭证或可丢弃的验证日志。

## 分发边界

构建导出应携带许可证及版权声明；仓库文档中的链接不能自动替代每个组件要求的随包材料。`SHA256SUMS.txt` 用于检查本目录材料的完整性，不证明授权已齐备。工具链源码补丁来源也不构成完整的源码到二进制认证。

本集合不证明启动片段和上游媒体资源已经获准分发，不审核平台认证或商标授权。Mesa 26 逐组件版权覆盖、资源来源和历史构建工具的许可问题仍见根目录 `THIRD_PARTY_NOTICES.md`。参见 [Godot 官方分发许可说明](https://docs.godotengine.org/en/stable/about/complying_with_licenses.html)。
