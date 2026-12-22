package server

// CanvasPreset is a stock canvas size aimed at the creator platforms 创哥 posts to.
type CanvasPreset struct {
	Key    string `json:"key"`
	Name   string `json:"name"`
	Width  int    `json:"width"`
	Height int    `json:"height"`
}

// canvasPresets are the sizes offered by `polyfork new` and the editor's
// "new project" dialog. Keys are stable; the AI refers to them by key.
var canvasPresets = []CanvasPreset{
	{Key: "xhs-3-4", Name: "小红书封面 3:4", Width: 1242, Height: 1656},
	{Key: "xhs-4-3", Name: "小红书方图 4:3", Width: 1440, Height: 1080},
	{Key: "bili-16-9", Name: "B站封面 16:9", Width: 1920, Height: 1080},
	{Key: "wx-9-16", Name: "视频号竖屏 9:16", Width: 1080, Height: 1920},
	{Key: "mp-900-383", Name: "公众号头图 900:383", Width: 900, Height: 383},
	{Key: "douyin-3-4", Name: "抖音封面 3:4", Width: 1080, Height: 1440},
	{Key: "yt-16-9", Name: "YouTube 缩略图 16:9", Width: 1280, Height: 720},
	{Key: "tiktok-9-16", Name: "TikTok 封面 9:16", Width: 1080, Height: 1920},
	{Key: "ig-reels-9-16", Name: "Instagram Reels 9:16", Width: 1080, Height: 1920},
	{Key: "ig-4-5", Name: "Instagram 帖子 4:5", Width: 1080, Height: 1350},
}

// Preset looks up a canvas preset by key, returning nil when unknown. Keys no
// longer listed (the 抖音 cover was 9:16 up to 1.0.3, the 小红书 square 1:1 up
// to 1.0.5) still work.
func Preset(key string) *CanvasPreset {
	switch key {
	case "douyin-9-16":
		return &CanvasPreset{Key: key, Name: "抖音竖屏 9:16", Width: 1080, Height: 1920}
	case "xhs-1-1":
		return &CanvasPreset{Key: key, Name: "正方形 1:1", Width: 1080, Height: 1080}
	}
	for i := range canvasPresets {
		if canvasPresets[i].Key == key {
			p := canvasPresets[i]
			return &p
		}
	}
	return nil
}

// Presets returns every canvas preset.
func Presets() []CanvasPreset {
	out := make([]CanvasPreset, len(canvasPresets))
	copy(out, canvasPresets)
	return out
}
