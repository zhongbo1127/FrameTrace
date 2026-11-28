# UI text shared by the XAML resources and dynamically rendered controls.
$script:PlatePlayerStrings = @{
    Title = @('帧迹 · 离线车牌检索','FrameTrace · Offline Plate Search')
    Product = @('帧迹','FrameTrace')
    Subtitle = @('离线车牌检索','Offline Plate Search')
    Folder = @('导入文件夹','Import folder')
    FolderTip = @('选择 TeslaCam 或普通视频目录，包含子文件夹','Open a video folder or TeslaCam folder, including subfolders')
    Open = @('＋  导入视频','＋  Import videos')
    OpenTip = @('选择一个或多个视频 (Ctrl+O)','Select one or more videos (Ctrl+O)')
    LangTip = @('界面语言','Interface language')
    Preview = @('视频预览','Video preview')
    Drop = @('拖入视频开始预览','Drop a video to preview it')
    DropFolder = @('也可直接导入 TeslaCam 文件夹','You can also import a TeslaCam folder.')
    RetryPlayback = @('重试播放','Retry playback')
    Play = @('播放','Play')
    Pause = @('暂停','Pause')
    PlayTip = @('播放或暂停 (空格)','Play or pause (Space)')
    MarkerList = @('当前视频的车牌首次出现及疑似车牌时刻','First sightings and possible plates in the current video')
    Playhead = @('视频进度','Video timeline')
    Rotate = @('旋转 90°','Rotate 90°')
    RotateTip = @('将当前视频预览顺时针旋转 90°','Rotate the preview 90° clockwise')
    Videos = @('视频列表','Videos')
    Retry = @('重试识别','Retry scan')
    Rescan = @('重新识别','Rescan')
    Weather = @('雨雾复查','Rain/fog scan')
    WeatherTip = @('使用雨雾增强并加密取帧，重新识别所选录像','Rescan the selected video with rain/fog enhancement and more frequent sampling.')
    Remove = @('移出列表','Remove')
    RemoveTip = @('从工作区移除此视频及识别记录，保留原始文件 (Delete)','Remove this video and its records from the list. The original file is kept (Delete).')
    Stop = @('停止识别','Stop scan')
    ImportedVideos = @('导入的视频列表','Imported videos')
    NoFiles = @('尚未导入视频','No videos imported')
    PlateRecords = @('车牌记录','Plate records')
    Search = @('按车牌号码筛选','Filter by plate number')
    Events = @('车牌及出现时间','Plates and sighting times')
    FrameTip = @('查看并跳转至全部核对帧','View the verified frames and jump to a timestamp')
    Idle = @('就绪','Ready')
    NoInputTitle = @('等待导入视频','Waiting for a video')
    NoInputBody = @('识别后可点击出现时间回看原片。','After a scan, select a sighting to review the video.')
    NoMatchTitle = @('当前视频没有匹配的车牌','No matching plates in this video')
    NoMatchBody = @('试试更短的号码片段。','Try fewer characters.')
    SuspectTitle = @('有疑似车牌待核对','Possible plates to review')
    SuspectBody = @('点击进度条上的问号，回看对应画面。','Select a question mark on the timeline to review the frame.')
    AnalyzingTitle = @('正在分析当前视频','Scanning this video')
    AnalyzingBody = @('通过多帧核对的车牌会显示在这里。','Plates appear here once confirmed across multiple frames.')
    IncompleteTitle = @('暂无已核对的车牌','No confirmed plates yet')
    IncompleteBody = @('查看视频列表中的识别状态，失败的任务可选择重试。','Check the status in the video list. If a scan failed, select Retry scan.')
    NoneTitle = @('识别完成，0 条确认记录','Scan complete. No confirmed plates.')
    NoneBody = @('可回看原片，或选中视频后点击「重新识别」。','Review the footage or select the video and choose Rescan.')
    Opening = @('正在打开视频','Opening video')
    Unavailable = @('视频暂时无法播放','Video cannot be played')
    PreviewError = @('暂时无法预览此视频','Preview unavailable')
    ProxyHint = @('请查看下方任务状态，兼容副本就绪后会自动载入。','Check the status below. The preview will open automatically when its compatible copy is ready.')
    Queued = @('等待识别','Queued')
    Preparing = @('准备中','Preparing')
    Scanning = @('识别中','Scanning')
    Done = @('识别完成','Scan complete')
    Failed = @('识别失败','Scan failed')
    Stopped = @('已停止','Stopped')
    Missing = @('文件缺失','File missing')
    FileCountLabel = @(' · {0} 条',' · Sightings: {0}')
    FileSuspects = @('本片有 {0} 处疑似车牌，可点击时间轴上的问号回看。','Possible plates: {0}. Select a question mark on the timeline to review.')
    FileNight = @('已对 {0} 个采样帧启用低光增强。','Frames processed with low-light enhancement: {0}.')
    FileWeather = @('雨雾增强处理了 {0} 个采样帧。','Frames processed with rain/fog enhancement: {0}.')
    MarkerSuspect = @('疑似车牌，号码待核对　{0}','Possible plate · review at {0}')
    MarkerFirst = @('{0}　首次出现 {1}','{0} · first seen at {1}')
    Evidence = @('{0} 帧核对','Verified in {0} frames')
    Unverified = @('待核对','Unverified')
    NoCarInfo = @('颜色、品牌及型号暂无可靠结果','Vehicle color, make and model could not be established.')
    MinEvidence = @('每一位字符均有至少 {0} 帧清晰支持。','Each character is clear in at least {0} frames.')
    SightingCount = @('{0} 次出现','Sightings: {0}')
    ReviewFrames = @('查看 {0} 个核对时刻  ›','Review timestamps ({0})  ›')
    PlateTotals = @('{0} 个号码 · {1} 次出现','Plates: {0} · Sightings: {1}')
    AccessibleSighting = @('{0}，{1}，{2}','{0}, {1}, {2}')
    PickFolder = @('选择包含视频的文件夹，也可以选择 TeslaCam 根目录。','Select a video folder or the root of a TeslaCam drive.')
    PickVideo = @('导入视频','Import videos')
    VideoFiles = @('视频文件','Video files')
    AllFiles = @('所有文件','All files')
}

$script:PlateEnglishValues = @{
    '前方'='Front'; '后方'='Rear'; '左侧'='Left'; '右侧'='Right'
    '左侧柱'='Left pillar'; '右侧柱'='Right pillar'; '左前侧'='Left fender'; '右前侧'='Right fender'
    '前方窄角'='Front narrow'; '前方广角'='Front wide'; '车内'='Cabin'
    '黑色'='Black'; '白色'='White'; '银灰色'='Silver gray'; '红色'='Red'; '蓝色'='Blue'
    '绿色'='Green'; '黄色'='Yellow'; '银色'='Silver'; '灰色'='Gray'
}

function Get-PlateText([string]$Key) {
    $value = $script:PlatePlayerStrings[$Key][$script:PlateStringIndex]
    if ($args.Count) { return ($value -f $args) }
    return $value
}

function Get-PlateLocalizedValue([string]$Value) {
    if ($script:PlateStringIndex -eq 1 -and $script:PlateEnglishValues.ContainsKey($Value)) {
        return $script:PlateEnglishValues[$Value]
    }
    return $Value
}
