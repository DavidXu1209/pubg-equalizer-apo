# PUBG 声音调试：Equalizer APO + ReaComp（多耳机自由选配与专属调音版）

适合 **Windows 10 / 11 x64**、任意电脑耳机（最初以 **HyperX 飓风三有线版 USB 声卡** 为基准验证；现在支持任意有线、无线 2.4G、3.5 mm 主板声卡或外置 USB 声卡耳机，可自由点选设备并按设备分别保存个人参数）。

项目本身只有纯脚本、教程与文本预设，**不修改游戏文件、不修改/替换系统底层声卡驱动文件、不添加开机自启、也不需要额外安装 Python、Node 或 Peace**。所有音效处理全部依托 Windows 官方支持的 **Equalizer APO** 音频处理对象与 **ReaPlugs 64 位 ReaComp** 插件完成，随时可以一键临时关闭或精确还原到启用前的状态。

---

## 目录

- [一、核心能力与三种用法怎么选](#一核心能力与三种用法怎么选)
- [二、八个一键脚本分别什么时候用](#二八个一键脚本分别什么时候用)
- [三、从零安装：完整操作顺序（新手必读）](#三从零安装完整操作顺序新手必读)
- [四、自由选择耳机与多设备记忆机制](#四自由选择耳机与多设备记忆机制)
- [五、自定义调参详解（Tune-PUBG.cmd）](#五自定义调参详解tune-pubgcmd)
- [六、驱动、声道与软件冲突体检（Status-PUBG.cmd）](#六驱动声道与软件冲突体检status-pubgcmd)
- [七、实机验真：确认音效真的经过耳机（Check-PUBG.cmd）](#七实机验真确认音效真的经过耳机check-pubgcmd)
- [八、进 PUBG 训练场与实战楼层试听方法](#八进-pubg-训练场与实战楼层试听方法)
- [九、内置两套预设的准确参数与换算原理](#九内置两套预设的准确参数与换算原理)
- [十、常见故障与排错清单](#十常见故障与排错清单)
- [十一、手动导入法（不用一键脚本时的替代方案）](#十一手动导入法不用一键脚本时的替代方案)
- [十二、验证范围与诚实边界声明](#十二验证范围与诚实边界声明)

---

## 一、核心能力与三种用法怎么选

先破除一个常见误区：**没有任何外部音效软件能 AI 识别“敌人脚步声”或把枪声、脚步、队友语音单独分离。** 游戏里的前后左右与上下楼区分，核心依然靠 PUBG 自身的 **HRTF（头部相关传输函数）**。外部音频处理真正能做的只有两件事：**改变不同频段的相对清晰度（EQ）**，以及 **控制极大声与极小声之间的动态差距（限幅/压缩）**。

项目内置 **两套成品预设 + 一套个人自定义向导**，三选一：

1. **Distance（默认推荐，`Enable-PUBG.cmd`）**
   - **目标**：保住远近距离感，拉清同层与隔层脚步差别，只挡住贴脸枪声/爆炸避免震耳。
   - **原理**：在 `3.2 kHz` 提升 `+3 dB`（`Q = 0.9`，覆盖约 `2–5 kHz`），同层脚步的高频摩擦与细节更清脆，而隔层脚步因为游戏自身做了闷化衰减，两者的音色反差会被放大；后面的 ReaComp 仅作为 `-6 dB` 峰值限幅器使用，**低于 `-6 dBFS` 的脚步声和远距离声音完全保持原比例**，不破坏远近判断。
   - **适合谁**：绝大多数把距离感、楼层分辨放在第一位的玩家。

2. **QuietSteps（强压缩备选，`Enable-PUBG-QuietSteps.cmd`）**
   - **目标**：极力放大远处很轻的声音、压低突发枪声。
   - **原理**：不加 EQ，直接用 `-18 dB / 4:1 / Wet +3 dB` 对全局动态进行压缩。
   - **代价**：大小声落差被压缩之后，**敌人离你 15 米还是 35 米会更难凭音量一眼判断**；开枪瞬间周围轻声也可能连带变暗。
   - **适合谁**：听力偏累、把游戏总音量开得很小，或者宁可先听见动静、再靠小地图和经验判断距离的玩家。

3. **Custom（分设备专属调音，`Tune-PUBG.cmd`）**
   - **目标**：解决“每副耳机频响不同、每个人耳感不同”的问题。
   - **原理**：以 `Distance` 或 `QuietSteps` 为起点，在黑框向导里直接用常见单位（`Hz`、`dB`、`ms`、`比值`）调整参数——包括**低频高通切掉轰炸区/发动机闷响、自定义清晰度频点与增益、自定义压枪声阈值/压缩比/恢复时间/Wet 增益、立体声或全声道作用域**，系统会自动换算成 ReaComp 归一化浮点数值，按这副耳机单独保存成一份专属档案，今后重新启用或换 USB 口后也不会被覆盖丢失。

---

## 二、八个一键脚本分别什么时候用

双击任一 `.cmd` 脚本时请**确保整个项目文件夹完整解压在一起**（不要把单独一个 `.cmd` 拖到桌面运行，也不要直接在压缩包内双击）。

| 脚本文件名 | 是否需要管理员权限 | 是否会断掉当前声音/语音 | 主要用途与使用时机 |
| :--- | :--- | :--- | :--- |
| **`Enable-PUBG.cmd`** | 需要（自动弹窗请求） | 否 | 一键启用默认的 **Distance** 预设。首次使用自动选耳机并备份原配置；用过之后再次双击会沿用你选过的耳机，换 USB 口后若设备名相同也会自动续绑。 |
| **`Enable-PUBG-QuietSteps.cmd`** | 需要 | 否 | 一键改用 **QuietSteps** 强压缩预设。想换回 Distance 时再双击 `Enable-PUBG.cmd` 即可。 |
| **`Select-PUBG.cmd`** | 需要 | 否 | **自由选择或切换耳机**。每次都会列出电脑里所有活动的播放设备（标注当前已保存、默认输出、默认通信、APO 是否已安装、声道数），选好耳机后再选想套用的预设（Distance / QuietSteps / 该耳机已保存的 Custom）。 |
| **`Tune-PUBG.cmd`** | 需要 | 否 | **为当前（或选定）耳机调一套自己的专属参数**。如果这副耳机以前保存过专属档案，支持直接一键重启用、在原参数上微调，或重置回模板起点。 |
| **`Status-PUBG.cmd`** | **不需要** | **绝对不会** | **日常不踢麦体检**。随时双击秒看当前启用了哪套预设、绑定的耳机在线吗、默认输出/默认通信设备是不是这副耳机、是否开了 7.1 多声道、后台有没有 Nahimic/Sonar/FxSound 等冲突音效软件在运行。 |
| **`Check-PUBG.cmd`** | 需要 | **会（短暂重启音频服务）** | **实机真生效验证**。请先关闭 PUBG 再运行！它会重启 `Audiosrv` 并向目标耳机播放 1 秒极小声的 1 kHz 测试音，读取 Equalizer APO 日志，确认声音确实经过了耳机且 ReaComp 已成功加载。 |
| **`Disable-PUBG.cmd`** | 需要 | 否 | **临时直通（关闭音效处理）**。把主配置切换成空旁路，适合进训练场 A/B 对比“开 vs 不开”的真实听感，或平时听歌看电影不想经过游戏预设时运行。**不会删除你保存的个人档案和初始备份**。 |
| **`Restore-Previous.cmd`** | 需要 | 否 | **彻底还原启用前状态**。把 `config.txt` 精确恢复到你第一次运行脚本之前的样子（如果原本没有 `config.txt`，则删除脚本生成的那份）。不会卸载 Equalizer APO 或 ReaPlugs，也不会删掉 `pubg-backups` 和 `pubg-profiles`。 |

> **重点提醒**：关闭 PUBG 游戏后，音效处理**不会**自动停止——因为 Equalizer APO 挂载在 Windows 音频引擎里，你在同一副耳机上听歌、看视频、开语音都会受到影响。平时不玩游戏时，双击 `Disable-PUBG.cmd` 临时关闭即可；下次要玩时再运行对应启用脚本。

---

## 三、从零安装：完整操作顺序（新手必读）

总流程一共 8 步：**下载并完整解压 → 接好耳机 → 安装 Equalizer APO → 在设备选择器勾选耳机 → 安装 ReaPlugs x64 → 选耳机并启用预设 → 冲突体检（Status）→ 实机验真（Check）并进训练场试听**。

### 第 1 步：下载并完整解压项目
1. 打开项目仓库：[https://github.com/DavidXu1209/pubg-equalizer-apo](https://github.com/DavidXu1209/pubg-equalizer-apo)（或通过网盘拿到的最新版压缩包）。
2. 如果从 GitHub 下载：点击绿色 **Code** 按钮 → **Download ZIP**（或直接点 [main.zip 下载链接](https://github.com/DavidXu1209/pubg-equalizer-apo/archive/refs/heads/main.zip)）。
3. **右键压缩包 → 全部解压**，放到任意方便管理的常规文件夹（例如 `D:\pubg`）。
4. 确认解压后的目录里能看到各个 `.cmd` 脚本以及 `presets`、`tools` 文件夹。

### 第 2 步：连接耳机并确认 Windows 输出
1. 把你要打游戏的耳机接入电脑（有线 USB 声卡建议插固定后置主板 USB 口，减少每次换口设备 ID 变更）。
2. 打开 Windows 声音设置，将默认输出设备切到这副耳机，放一段音乐确认声音确实从耳机里出来。
3. **先把系统音量和游戏音量固定在平常舒适偏低的水平**，再开始后续调试。

### 第 3 步：安装 Equalizer APO（主处理引擎）
1. 前往官方下载页：[SourceForge - Equalizer APO](https://sourceforge.net/projects/equalizerapo/files/)，本项目验证版本为 **1.4.2 x64**（[直链下载 EqualizerAPO-x64-1.4.2.exe](https://sourceforge.net/projects/equalizerapo/files/1.4.2/EqualizerAPO-x64-1.4.2.exe/download)）。
2. 双击运行，允许管理员权限，一路 Next。
3. **安装路径必须保留默认**：`C:\Program Files\EqualizerAPO`（不要装到桌面或带特殊权限的个人文件夹，否则 Windows 音频服务可能无权读取插件和配置）。

### 第 4 步：在 Device Selector（设备选择器）中绑定你的耳机
安装结束时通常会自动弹出 **Device Selector / 设备选择器**（如果没弹，可从开始菜单搜 `Device Selector` 打开）：
1. 在上方 **Playback devices / 播放设备** 列表中找到你实际要用的耳机（例如 `HyperX Cloud III`、`Realtek(R) Audio Headphones`、其他 USB 耳机或无线接收器）。
2. **只勾选你这副耳机前面的复选框**（不要去勾 `Capture devices / 录音设备` 里的麦克风，也不要把全电脑所有设备全勾上）。
3. 点击 **OK / 确定**。如果提示重启电脑，先保存工作再重启。
4. 如果这里就弹出红叉或 `Initialize failed`，说明当前驱动的 APO 挂载有问题，**先看第十节排错，不要忽略红叉直接往下走**。

### 第 5 步：安装 ReaPlugs 64 位插件（ReaComp）
1. 打开官方页面：[https://www.reaper.fm/reaplugs/](https://www.reaper.fm/reaplugs/)。
2. 注意看清：**不要下页面最上方完整的 REAPER 宿主软件**，往下找并下载 **ReaPlugs VST v2.36 64-bit**。
3. 安装时勾选 **ReaComp** 组件，路径保留默认位置。
4. 安装完确认能看到：`C:\Program Files\VSTPlugins\ReaPlugs\reacomp-standalone.dll`。
   - **必须是 64 位版本**。脚本会自动读取 DLL 的 PE 头校验位数，误装 32 位会直接报错拦截。

### 第 6 步：选择耳机并写入预设
- 如果你使用的是 **HyperX Cloud III** 且希望直接使用默认预设：双击 **`Enable-PUBG.cmd`** 即可自动匹配并启用 **Distance**。
- 如果你使用的是 **其他品牌耳机、无线版、3.5 mm 接口，或电脑上同时插着多个播放设备**：推荐直接双击 **`Select-PUBG.cmd`**，在设备列表里输入数字编号选中你的耳机，再选择预设（`1. Distance` / `2. QuietSteps` / `3. Custom`）。
- 如果脚本提示 `Equalizer APO is not installed on this headphone yet` 并帮你弹开了 `DeviceSelector.exe`：说明这副耳机（或你刚刚换插的 USB 口）还没在 APO 里勾过，勾选确定（要求重启就重启）后再重新跑一遍刚才的脚本即可。

### 第 7 步：免打断体检与实机验真
1. 先双击 **`Status-PUBG.cmd`**（不会断语音），确认 `Setup check : OK`，并且下面没有 `NOTE:` 警告（例如默认通信设备不对、7.1 多声道警告、或后台冲突音效提示）。
2. 关掉 PUBG 游戏，双击 **`Check-PUBG.cmd`**，等待 1 秒测试音播放完毕，看到绿色的 **`LIVE CHECK PASSED`**，说明配置写入、设备匹配与 ReaComp 加载全部在 Windows 音频引擎里真正生效了。

---

## 四、自由选择耳机与多设备记忆机制

新版脚本彻底取消了对单一款式耳机的死绑定：

- **随时自由切换设备**：运行 `Select-PUBG.cmd` 时，会按如下格式列出所有处于活动状态的播放设备，方便一眼分辨不会选错：
  `1. Speakers (Realtek(R) Audio) [Default, APO:No, 2ch]`
  `2. My Headset (USB Audio) [Saved, Comms, APO:Yes, 2ch]`
  各标签含义：
  - `Saved`：当前脚本配置文件绑定的耳机；
  - `Default`：Windows 默认播放设备（游戏主要走这里）；
  - `Comms`：Windows 默认通信设备（Discord / KOOK / YY / 游戏内组队语音常走这里）；
  - `APO:Yes / APO:No`：Equalizer APO 是否已经安装到这个设备；
  - `2ch / 8ch`：Windows 当前给该设备配置的声道数。
- **记住你的耳机名称**：启用成功后，`.pubg-apo-state.json`（v2 格式）会同时记下该设备的 `DeviceId`（GUID）和 `DeviceName`（友好名称）以及当前预设类型。
- **换 USB 口或驱动小更新后自动续绑**：只要新设备的名字和上次保存的一样（比如把 USB 声卡从机箱前面板插到后面板，Windows 分配了新 GUID），再次运行 `Enable-PUBG.cmd` 或 `Tune-PUBG.cmd` 时会自动认出同一副耳机的新 ID，无需重新从头猜设备；如果你把自定义调音档案保存在 `pubg-profiles/` 下，即使 GUID 变了，脚本也会优先按新 GUID 找不到时**自动回退按设备名找回你以前调好的参数**。
- **多副耳机各自保存专属调音**：每副耳机调好的参数都独立保存在 `C:\Program Files\EqualizerAPO\config\pubg-profiles\<设备GUID>.json` 里，互相不覆盖。

---

## 五、自定义调参详解（Tune-PUBG.cmd）

双击 **`Tune-PUBG.cmd`** 后，如果当前耳机已经有保存过的个人档案，脚本会先让你选 4 个入口之一：
1. **直接重新启用已保存的专属档案**（比如刚才用 `Disable-PUBG.cmd` 临时关闭了，现在想原封不动开回来，直接按回车就行）；
2. **基于已保存的专属档案继续微调**；
3. **从 `Distance` 初始参数重新开始调**；
4. **从 `QuietSteps` 初始参数重新开始调**。

向导里的每一个参数都支持 **直接按回车沿用括号里的 `[default: ...]` 默认值**，以下是每个选项在 PUBG 里的真实听感意义与安全调整区间：

### 1. 低频高通滤波（High-Pass Filter，可选）
- **问题**：`Enable low-frequency high-pass cut to reduce bomb/engine rumble? (y/n)`（默认 `n`）→ 截止频率 `20–300 Hz`（默认 `70 Hz`）。
- **原理与作用**：Equalizer APO 会插入一条 `Filter: ON HP Fc XX Hz`（12 dB/oct 巴特沃斯高通）。打开并设在 `60–80 Hz` 可以适度削减载具发动机低频轰鸣、轰炸区极低频震动和手雷沉闷余波——**这不仅能缓解耳朵发闷，还能避免极低频能量提前撞上限幅器门限，导致交火/轰炸时把中高频脚步一起拖暗。**
- **建议范围**：默认先关（保持原味）；如果觉得载具/轰炸区太轰头或交火时脚步被压暗，可打开试 `60–80 Hz`，**不要超过 `120 Hz`**，否则枪声和部分脚步落地低频质感会发薄。

### 2. 同层脚步清晰度 EQ（Presence Peak EQ）
- **问题**：开关 `(y/n)` → 中心频率 `EqFreqHz`（`200–16000 Hz`，默认 `3200`）→ 增益 `EqGainDb`（`-12 ~ +12 dB`，默认 `3`）→ 带宽 `EqQ`（`0.2–10`，默认 `0.9`）。
- **听感意义**：
  - 中心频率 `2500–4000 Hz` 是鞋子摩擦木板、水泥、草地、楼梯踏步最主要的中高频能量区。
  - **太尖、听久了耳朵累**：把增益从 `+3` 降到 `+1.5` 或 `+2 dB`，或者把 `Q` 从 `0.9` 调窄到 `1.2–1.4`，也可以把中心频率稍微往下挪到 `2800–3000 Hz`。
  - **同层和隔层反差不够明显**：可试着把增益提到 `+4` dB（不建议盲目加到 `+6` 以上，容易让玻璃碎裂声和枪械金属声刺耳）。

### 3. ReaComp 动态 / 限幅核心参数
所有数值全部填日常 dB / ms / 比值，脚本会在底层自动帮你换算成 ReaComp 插件需要的归一化小数：

- **Threshold（阈值，`ThreshDb`，`-60 ~ 0 dB`）**
  - Distance 默认 `-6`（只在声音非常响接近满幅时才出手压制）；QuietSteps 默认 `-18`（连中等音量都会开始压缩）。
  - **怎么调**：开枪还是炸耳，就把 `-6` 往低调（如 `-9` 或 `-12 dB`）；感觉交火时其他声音明显跟着忽暗，就把阈值往 `0` 方向调高（如 `-4` 或 `-6 dB`）。
- **Ratio（压缩比，`Ratio`，`1 ~ 100`）**
  - Distance 默认 `20`（20:1，近似硬限幅器）；QuietSteps 默认 `4`（4:1，温和压缩）。
  - **怎么调**：只想死守上限挡爆音就用 `10 ~ 20`；想做动态均衡但不想压太死就用 `3 ~ 6`。
- **Release（恢复时间，`ReleaseMs`，`1 ~ 5000 ms`）**
  - Distance 默认 `50` ms；QuietSteps 默认 `80` ms。
  - **怎么调**：控制“大声结束后，系统要多久才松手放回正常音量”。如果觉得刚开完枪后脚步迟迟回不来，调小到 `35–60 ms`；如果觉得声音一阵一阵发抖（抽吸感明显），调大到 `100–150 ms`。
- **Knee（过渡范围，`KneeDb`，`0 ~ 24 dB`）**
  - Distance 默认 `2` dB；QuietSteps 默认 `3` dB。数值越大，从“不压缩”过渡到“压缩”的拐点越圆滑自然；`0–2 dB` 更干脆。
- **Wet（处理后输出增益，`WetDb`，`-24 ~ +12 dB`）**
  - Distance 默认 `0` dB（保证未超阈值的小声音丝毫不增不减，原封不动保留远近听感）；QuietSteps 默认 `+3` dB（把整体小声抬高）。
  - **警告**：如果 `Wet > 0 dB`，所有轻声音和环境底噪都会一起变响，相当于帮你推高了前置音量，远近尺度感一定会改变。

### 4. 作用声道（Channel Scope：`L R` 或 `all`）
- **默认推荐保持 `L R`（立体声）**：PUBG 本身就是双声道立体声 + HRTF 空间算法。使用 `L R` 能确保左右声道进同一个立体声 ReaComp 实例联动压缩，**绝对不会破坏左右声像比例**。
- **什么时候需要注意**：如果 `Status-PUBG.cmd` 检测到你的 USB 声卡或虚拟环绕驱动在 Windows 里开着 **6ch / 8ch（5.1 / 7.1 环绕）**，它会提醒你。**最佳做法是回 Windows 声音设置把耳机改成双声道立体声（并关掉 7.1 虚拟环绕）**；只有当你明确要保留多声道输出且希望环绕声道也被 EQ/插件处理时，才在 `Tune-PUBG.cmd` 里选 `all`（`Channel: all`，注意多声道会分成独立处理对，空间平衡不如立体声一致）。

---

## 六、驱动、声道与软件冲突体检（Status-PUBG.cmd）

双击 **`Status-PUBG.cmd`** 不会修改任何文件、不会重启音频服务、也不会打断你的 YY / KOOK / Discord / 游戏语音。它会一次完成以下 5 项环境核查：

1. **配置与文件状态核查**：检查 `.pubg-apo-state.json`、`config.txt` 是否仍归脚本管理（如果被其他软件或手工改动过，立刻提示保护状态），并显示当前激活的预设名称与声道设置。
2. **耳机连接与 APO 安装核查**：核对绑定的 `DeviceId` 当前是否在线；如果掉线了但电脑里插着同名耳机（例如刚换过 USB 口），直接列出新设备 ID；并核对 `HKLM:\SOFTWARE\EqualizerAPO\Child APOs\<GUID>` 是否已安装 APO。
3. **双默认输出角色核查（游戏输出 + 语音输出）**：
   - 同时检查 Windows **默认播放设备（Console, role=0）** 和 **默认通信设备（Communications, role=2）**。
   - 很多人遇到“游戏里有效果但队友语音爆音”或者“游戏反而没进预设”，就是因为这两个默认角色分别指到了不同设备（比如一个指了显示器音频或旧声卡）。
4. **声道模式核查**：通过 WASAPI `IAudioClient.GetMixFormat()` 实时读取当前耳机声道数和采样率（例如 `2ch/48000Hz` 或 `8ch/48000Hz`），若发现多声道配 `L R` 会主动给出 `NOTE:` 提醒。
5. **第三方音效服务与虚拟声卡冲突识别（纯只读提醒）**：
   - 自动扫描正在运行的常见第三方音频增强服务：**Nahimic / A-Volute、FxSound、SteelSeries Sonar / GG、Dolby Audio / Atmos、Razer / THX Spatial、Creative Sound Blaster**。
   - 自动扫描活动播放列表里的虚拟中转音频端点（如 `SteelSeries Sonar`、`FxSound`、`VoiceMeeter`、`THX Spatial`）。
   - **注意**：脚本只做提示、**绝不越权停用或修改你的系统服务**。如果你看到这类提示，请打开对应软件关掉里面的均衡器、压缩器、响度均衡或虚拟环绕，并确认 Windows 和 PUBG 直接输出到物理耳机本身，避免两套音效叠加打架。

---

## 七、实机验真：确认音效真的经过耳机（Check-PUBG.cmd）

**“配置已写入”不等于“Windows 音频引擎真的应用了处理”。**

关掉 PUBG 后双击 **`Check-PUBG.cmd`**（需要管理员权限），它会按顺序做 4 件事：
1. 先跑一遍上述完整体检，如果有配置缺失、耳机未连接或未勾选 APO，直接拦截报错；如果检测到 `TslGame.exe`（PUBG）正在运行，也会拒绝重启音频服务，防止游戏掉声音。
2. 临时开启 Equalizer APO 注册表里的 `EnableTrace`，重启 `Audiosrv` 并重启相关依赖服务，然后轮询等待该耳机端点恢复就绪。
3. 绕开 Windows 默认输出限制，**直接向目标耳机端点** 播放 1 秒极小幅度的 `1 kHz` 正弦测试音（兼容 32-bit float 及 16/24/32-bit PCM 混音格式）。
4. 在 `finally` 块里立刻把 `EnableTrace` 恢复为检查前的原始值，再截取并解析这段新增的 `EqualizerAPO.log`：
   - 核对目标设备 GUID 是否被 `DeviceFilterFactory` 成功匹配；
   - 核对 `reacomp-standalone.dll` 是否被成功加载；
   - 检查是否出现任何 `(ERROR)` 或 `(CRITICAL)` 日志行。

只有三项全过才会输出绿色的 **`LIVE CHECK PASSED`**。期间正在播放声音的视频、浏览器或语音软件会中断一下，检查完暂停再点播放或重开即可恢复。

---

## 八、进 PUBG 训练场与实战楼层试听方法

调试时遵守一条铁律：**一次只改一个变量，并固定 Windows 音量与游戏内主音量，切勿同时开启第二套音效。**

1. **基础对比流程**：
   - 进训练场拿同一把熟悉的步枪，站在固定距离听：单发射击、全自动扫射、换弹声、旁边人物移动声。
   - 用 `Disable-PUBG.cmd` 听 30 秒原声，再切回 `Enable-PUBG.cmd`（或 `Tune-PUBG.cmd` 第 1 项）听 30 秒，对比是否出现明显爆音、失真或声音忽大忽小。
2. **Distance 预设重点：两层楼脚步对比测试**：
   - 找一栋两层或三层房，你站在二楼不动，让队友分别在**一楼（隔层）**和**二楼（同层）**走/跑同一段距离，再互换楼层测试。
   - 重点辨别两件事：**同层脚步的高频摩擦是否明显更清脆**、**隔层脚步是否仍保有发闷的区别**；同时让队友从 40 米外直线跑近，确认音量大小变化是否连续自然、有没有突然断层。
3. **交火掩蔽检查**：
   - 让队友在你附近走动，同时你自己开枪或投掷手雷，看枪声结束瞬间脚步声能否在 50–80 ms 内迅速清晰回来，而不会被长时间一起压没。

---

## 九、内置两套预设的准确参数与换算原理

预设模板保存在项目 [presets](file:///d:/pubg/presets) 目录下；写入 APO 配置目录时会把路径替换为你本机实际存在的 64 位 `reacomp-standalone.dll` 路径。

### 1. Distance（默认，[presets/PUBG-CloudIII.txt](file:///d:/pubg/presets/PUBG-CloudIII.txt)）
- **EQ**：`Filter: ON PK Fc 3200 Hz Gain 3 dB Q 0.9`
- **ReaComp**：Threshold `-6 dB`、Ratio `20:1`、Attack `0 ms`、Release `50 ms`、Knee `2 dB`、RMS `0 ms`（峰值检测）、Dry 静音、Wet `0 dB`、Auto make-up 关、Pre-comp `0 ms`。

### 2. QuietSteps（压缩备选，[presets/PUBG-CloudIII-QuietSteps.txt](file:///d:/pubg/presets/PUBG-CloudIII-QuietSteps.txt)）
- **EQ**：无
- **ReaComp**：Threshold `-18 dB`、Ratio `4:1`、Attack `0 ms`、Release `80 ms`、Knee `3 dB`、RMS `0 ms`（峰值检测）、Dry 静音、Wet `+3 dB`、Auto make-up 关、Pre-comp `0 ms`。

### 3. ReaComp 归一化数值换算表（为什么配置文件里是小数）
ReaComp 保存到 Equalizer APO 里的不是 dB 或 ms，而是 VST 内部归一化参数。千万不要手动把文件里的数字直接改成 `-6` 或 `50`——使用 `Tune-PUBG.cmd` 时脚本会自动按以下实测公式生成：
- 阈值：`Thresh = 10^(ThreshDb / 20)`（例：`-6 dB` → `0.50118723`，`-18 dB` → `0.12589254`）
- 压缩比：`Ratio = (Ratio - 1) / 99`（例：`20:1` → `0.19191919`，`4:1` → `0.03030303`）
- 恢复时间：`Release = ReleaseMs / 5000`（例：`50 ms` → `0.01`，`80 ms` → `0.016`）
- 过渡范围：`Knee = KneeDb / 24`（例：`2 dB` → `0.08333333`，`3 dB` → `0.125`）
- 输出补偿：`Wet = 10^(WetDb / 20)`（例：`0 dB` → `1`，`+3 dB` → `1.41253754`）

### 4. 本机状态、备份与个人档案存放位置
以下文件只存储在你的本机 Equalizer APO 配置目录（默认 `C:\Program Files\EqualizerAPO\config`），**不会上传到 GitHub**：
- `config.txt`：APO 当前主配置（启用期间第一行带 `# Managed by pubg-equalizer-apo` 标记）。
- `pubg-cloudiii.txt`：脚本当前写入激活的耳机预设文件。
- `.pubg-apo-state.json`：管理状态记录（v2 格式记录原备份路径、选中设备 ID/名称、当前预设类型与声道模式）。
- `pubg-backups\config-*.txt`：首次接管前的原始 `config.txt` 逐字节备份（连续切换预设或关闭期间不会覆盖这份初始备份）。
- `pubg-profiles\<device-guid>.json`：你在 `Tune-PUBG.cmd` 中为每副耳机保存的个人专属物理参数档案。

---

## 十、常见故障与排错清单

- **脚本写完预设，但进游戏声音毫无变化**
  1. 先运行 `Status-PUBG.cmd` 看 `Setup check` 和 `NOTE`：最常见是换 USB 口或驱动更新导致设备 ID 变了、或者 Windows 默认播放设备指到了音箱/显示器；
  2. 确认耳机在 Windows 属性里没有把“音频增强（Audio Enhancements）”整项关掉，否则 Equalizer APO 根本不会被加载；
  3. 再关掉 PUBG 运行 `Check-PUBG.cmd` 看是设备未匹配还是插件未加载；
  4. 确认游戏内或系统未使用 **ASIO / WASAPI 独占模式**（独占模式会直接绕过系统音效层，参见 [Equalizer APO 官方文档](https://sourceforge.net/p/equalizerapo/wiki/Documentation/)）。

- **Device Selector 显示红叉或报错 `Initialize failed / 拒绝访问`**
  - 先确认 APO 安装在 `C:\Program Files\EqualizerAPO`（`LOCAL SERVICE` 音频服务对桌面/用户目录默认没有读取权限），按官方工具提示修复或重启电脑；不要粗暴对整个 `Users` 目录放宽权限。部分主板/USB 声卡在 `Troubleshooting options` 中需要把安装模式从 `LFX/GFX` 切换为 `SFX/EFX` 才能正常挂载（属于官方设备选择器自带排错项）。

- **设备选择器或配置编辑器报 `Qt platform plugin` 错误**
  - 请从 Windows 开始菜单启动，或检查快捷方式的“起始位置”是否为 `C:\Program Files\EqualizerAPO`；若仍异常，用官方安装包覆盖修复，不要从其他软件复制 Qt DLL 混用。

- **脚本报错找不到 ReaComp 或提示需要 x64 版本**
  - 说明没装 ReaPlugs、误装了完整版 REAPER，或者装成了 32 位。去官网重新下 **ReaPlugs VST v2.36 64-bit** 并安装到默认路径。

- **提示 `config.txt was changed outside this manager`**
  - 脚本发现了你在管理期间用编辑器或其他工具改写了 `config.txt`。为防止把你手动写好的规则抹掉，脚本会拒绝覆盖。请先打开 `C:\Program Files\EqualizerAPO\config\config.txt` 检查差异，或者参考 `pubg-backups\` 中的备份处理好后再用脚本接管。

- **运行 `Check-PUBG.cmd` 时报错或提示先关 PUBG**
  - 检查期间会重启 `Audiosrv` 服务，检测到 `TslGame.exe` 运行中会主动中止以保护游戏音频流不断开；请退出游戏后再检测。

---

## 十一、手动导入法（不用一键脚本时的替代方案）

如果你已经熟悉 Equalizer APO 图形编辑器，只想手动导入：
1. 把 [presets/PUBG-CloudIII.txt](file:///d:/pubg/presets/PUBG-CloudIII.txt) 或 [presets/PUBG-CloudIII-QuietSteps.txt](file:///d:/pubg/presets/PUBG-CloudIII-QuietSteps.txt) 复制到 `C:\Program Files\EqualizerAPO\config\`。
2. 手动备份原 `config.txt`，然后打开配置编辑器，先添加 **Device / 设备选择** 选中你的耳机（以及可选的 `Channel: L R`），再添加 **Include** 引入刚才复制的预设文件。
3. 若 ReaPlugs 装在非默认位置，在 `VSTPlugin` 行重新选择你的 64 位 `reacomp-standalone.dll`。
4. **注意**：手动配置没有交给脚本管理时，不要用 `Disable-PUBG.cmd` 或 `Restore-Previous.cmd` 操作它；也不要在已经跑过一键脚本后再手动 `Include` 一遍，否则效果会叠加翻倍。

---

## 十二、验证范围与诚实边界声明

- **本地管理与回归测试（临时目录隔离测试，不改动主机设置）**：
  - 开发者可随时运行以下命令执行全量自动化测试：
    `powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Configuration.ps1`
  - 已验证：首次备份与精确还原、无原配置还原删除、单设备作用域限制、大小写不敏感 DLL 路径替换、DLL 64 位校验、手动修改保护、v1/v2 状态文件兼容、任意非预设型号耳机在换 USB 口后按设备名找回、个人物理参数转 ReaComp 归一化数值准确度、分设备档案持久化和设备名回退查找、默认播放/通信双角色警告、多声道 `Channels > 2` 告警、Nahimic/Sonar 冲突检测以及 Equalizer APO Trace 日志解析。
- **ReaComp 离线音频信号实测（基于本机安装的 64 位 `reacomp-standalone.dll`）**：
  - **Distance 参数**：`-40 / -20 / -10 dBFS` 输入信号增益均为 `0.0 dB`（轻声完全不变，左右比例维持 `0.5`），`0 dBFS` 满幅信号被压低约 `5.7 dB`（`-5.69 dB`），突增满幅方波输出峰值为 `0.5188`（不削波）。
  - **QuietSteps 参数**：`-40 dBFS` 小信号增益约 `+3 dB`，`-6 dBFS` 大信号增益约 `-6 dB`，左右比例保持 `0.5`。
- **尚未覆盖的部分（必须坦诚说明）**：
  - 上述测试为合成正弦/方波信号离线测试与配置逻辑回归测试，**不等同于 PUBG 游戏内真实脚步可听距离验证**；
  - `Distance` 新增的 `3.2 kHz +3 dB` 对不同楼层区分的实听效果，以及不同个人自定义低频高通对特定耳机的实际听感，仍需要按第八节方法在游戏训练场内亲自对比确认。本项目不是任何主播已核实的“原版参数”。

## 官方参考资料

- [Equalizer APO 项目主页与下载](https://sourceforge.net/projects/equalizerapo/)
- [Equalizer APO 安装、配置与排错 Wiki](https://sourceforge.net/p/equalizerapo/wiki/Documentation/)
- [Equalizer APO 配置命令语法参考](https://sourceforge.net/p/equalizerapo/wiki/Configuration%20reference/)
- [ReaPlugs 下载与 ReaComp 官方说明](https://www.reaper.fm/reaplugs/)
