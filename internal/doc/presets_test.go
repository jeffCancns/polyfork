package doc

import "testing"

func TestDouyinCoverPreset(t *testing.T) {
	p := CanvasPresetByKey("douyin-3-4")
	if p == nil || p.Width != 1080 || p.Height != 1440 {
		t.Fatalf("douyin cover: %+v", p)
	}
	if p := CanvasPresetByKey("xhs-4-3"); p == nil || p.Width != 1440 || p.Height != 1080 {
		t.Fatalf("xhs landscape: %+v", p)
	}
	// The key up to 1.0.3 keeps its size, and is no longer offered.
	if old := CanvasPresetByKey("douyin-9-16"); old == nil || old.Height != 1920 {
		t.Fatalf("old key: %+v", old)
	}
	for _, k := range canvasPresetKeys() {
		if k == "douyin-9-16" {
			t.Fatal("old key still offered")
		}
	}
}
