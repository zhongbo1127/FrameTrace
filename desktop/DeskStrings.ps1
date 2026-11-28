# Language resources for local jobs, file status and startup dialogs.
$script:deskStrings = @{
    ImportHint = @('导入视频或 TeslaCam 文件夹，识别将在这台电脑上自动开始。', 'Import videos or a TeslaCam folder to start recognition on this PC.')
    Waiting = @('等待识别', 'Waiting for recognition')
    Missing = @('原文件不在此路径，请连接原磁盘或重新导入。', 'The source file is missing. Reconnect the drive or import it again.')
    WaitingPreview = @('等待生成兼容预览', 'Waiting to create a compatible preview')
    Orientation = @('正在检查视频方向', 'Checking video orientation')
    DoneCount = @('识别完成，共 {0} 条记录', 'Analysis complete. Confirmed appearances: {0}.')
    Upright = @('按原片方向生成正向预览', 'Preparing an upright preview')
    Discovering = @('正在查找可导入的视频…', 'Looking for videos to import…')
    UnreadableList = @('读取导入清单失败，请检查文件夹权限。', 'Could not read the import list. Check folder permissions.')
    Imported = @('已导入或重新检查 {0} 个视频。时间显示为各段原片的相对时间。', 'Videos imported or checked: {0}. Times are relative to the start of each clip.')
    NoVideos = @('没有找到支持的视频。请选择 MP4、MOV、MKV 等文件或包含这些文件的文件夹。', 'No supported videos found. Choose video files such as MP4, MOV or MKV, or a folder containing them.')
    Skipped = @(' 有 {0} 项无法读取。', ' Unreadable items: {0}.')
    MakingPreview = @('正在生成本机兼容预览', 'Creating a compatible preview on this PC')
    Analyzing = @('正在逐段分析并跨帧核对', 'Analyzing the clip and verifying plates across frames')
    PlaybackFailed = @('此视频的兼容预览仍无法播放，请检查原文件或重试。', 'The compatible preview could not be played. Check the source file or try again.')
    PreparingPreview = @('正在准备兼容预览', 'Preparing a compatible preview')
    Removed = @('文件已移出列表，原视频仍保存在原处。', 'Removed from the list. The original video remains on disk.')
    Cancelled = @('已取消，可以重新开始', 'Analysis stopped. You can retry it.')
    ReviewStopped = @('复查未完成，显示上次已完成的记录。', 'Review did not finish. Showing the last completed results.')
    Reconnect = @('请连接原磁盘或从新位置导入。', 'Reconnect the original drive or import the file from its new location.')
    RetryQueued = @('已加入重试队列', 'Queued for another attempt')
    ReadyPlayback = @('识别完成，可播放兼容预览', 'Analysis complete. The compatible preview is ready.')
    ReadyAnalysis = @('兼容预览就绪，等候识别', 'Preview ready. Waiting for recognition.')
    DecodeFailed = @('无法解码此视频。文件可能损坏或编码不受支持。', 'Could not decode this video. The file may be damaged or its codec may be unsupported.')
    TeslaDecrypt = @(' 若该片段启用了特斯拉录像加密，请先在车机行车记录仪中选中片段，使用锁形按钮解密，再导入。', ' If this TeslaCam clip is encrypted, select it in the vehicle''s Dashcam viewer and use the lock button to decrypt it before importing.')
    Verified = @('识别完成，共 {0} 条通过多帧核对的记录', 'Analysis complete. Appearances verified across frames: {0}.')
    AnalyzePreview = @('改用兼容预览识别', 'Analyzing the compatible preview')
    WorkerFailed = @('识别任务未完成（退出码 {0}），请重试。', 'Recognition did not finish (exit code {0}). Please retry.')
    Queue = @('{0}  ·  {1}  ·  队列 {2} 项', '{0}  ·  {1}  ·  In queue: {2}')
    AlreadyOpen = @('帧迹已经打开。请在现有窗口中拖入文件或文件夹。', 'FrameTrace is already open. Drag files or folders into its window.')
    Title = @('帧迹', 'FrameTrace')
    StartupError = @('启动或运行遇到问题。{0}{1}{0}日志：{2}', 'FrameTrace encountered an error.{0}{1}{0}Log: {2}')
    CannotSaveLanguage = @('无法保存语言设置。请检查设置文件夹的写入权限。', 'Could not save the language setting. Check write access to the settings folder.')
    ModelsMissing = @('缺少本地车牌识别程序或运行组件，请完整解压新版软件包。', 'Recognition components are missing. Extract the entire release archive and try again.')
    RuntimeFailed = @('本地车牌识别组件未能完成任务（{0}）。请确认使用 Windows x64 且软件包已完整解压。', 'Local recognition failed ({0}). Check that you are using 64-bit Windows and that the release archive was fully extracted.')
    MediaCancelled = @('已取消视频兼容处理。', 'Preview conversion stopped.')
    NoDecoder = @('无法启动本机媒体解码器。', 'Could not start the local media decoder.')
    Converting = @('正在生成本地兼容预览。', 'Creating a compatible local preview.')
    DecoderMissing = @('随附的本地媒体解码器不完整。', 'The bundled media decoder is incomplete.')
    NoTrack = @('文件中没有可读取的视频轨道。', 'The file has no readable video track.')
    ConversionFailed = @('本地视频转换失败。{0}', 'Local video conversion failed. {0}')
    CheckUpright = @('无法验证已转正的视频预览。', 'Could not verify the upright video preview.')
    UnbakedRotation = @('预览仍保留未处理的旋转标记。', 'The preview still contains an unapplied rotation tag.')
    WrongDimensions = @('预览的横竖尺寸与视频旋转标记不一致。', 'The preview dimensions do not match the video''s rotation tag.')
    WinPreview = @('Windows 正在生成本地兼容预览。', 'Windows is creating a compatible local preview.')
    WinEncoder = @('Windows 编码器未能生成 H.264 预览。', 'The Windows encoder could not create an H.264 preview.')
    DistinctPaths = @('原片、输出和状态必须使用不同文件。', 'The source, output and status paths must refer to different files.')
    Disconnected = @('原视频文件不存在或设备已拔出。', 'The source video is missing or the device was disconnected.')
    CheckingCodec = @('正在检查视频编码。', 'Checking the video codec.')
    WinFallback = @('正在使用 Windows 本地媒体组件生成预览。', 'Creating a preview with Windows media components.')
    BadPreview = @('解码器未生成有效视频。', 'The decoder did not produce a valid video.')
    PreviewReady = @('本地兼容预览已就绪。', 'The compatible local preview is ready.')
    CannotPreview = @('无法生成预览。', 'Could not create the preview. ')
}

# Format both languages once when a status changes. Report data, paths and plate strings
# are supplied as arguments and never passed through a text-translation operation.
function New-DeskText([string]$Key, [object[]]$Values = @()) {
    $pair = $script:deskStrings[$Key]
    if (!$pair) { throw "Unknown FrameTrace message key $Key" }
    [pscustomobject]@{ Zh=($pair[0] -f $Values); En=($pair[1] -f $Values) }
}
function Join-DeskText($First, $Second, [string]$Separator = '') {
    [pscustomobject]@{ Zh=$First.Zh + $Separator + $Second.Zh; En=$First.En + $Separator + $Second.En }
}
function Get-DeskText($Pair, [string]$Language = $script:deskLanguage) {
    if ($Language -eq 'en-US') { return $Pair.En }
    return $Pair.Zh
}
function New-DeskWorkerError([string]$Key, [object[]]$Values = @()) {
    $pair = New-DeskText $Key $Values
    $errorObject = [Exception]::new($pair.Zh)
    $errorObject.Data['FrameTraceEnglish'] = $pair.En
    return $errorObject
}
function Get-DeskExceptionText([Exception]$ErrorObject) {
    $english = $ErrorObject.Data['FrameTraceEnglish']
    if (!$english) { $english = $ErrorObject.Message }
    [pscustomobject]@{ Zh=$ErrorObject.Message; En=$english }
}
function Get-DeskWorkerText($Report) {
    $english = if ($Report.messageEn) { $Report.messageEn } else { $Report.message }
    [pscustomobject]@{ Zh=$Report.message; En=$english }
}
