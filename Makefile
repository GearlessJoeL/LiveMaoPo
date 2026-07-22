APP_NAME = OPPO实况照片导入助手
EXEC_NAME = OPPO-LivePhoto-Importer
BUNDLE_ID = com.livephoto.oppo-importer
SWIFTC = swiftc
SDK = $(shell xcrun --show-sdk-path --sdk macosx)
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
SRC = $(shell find Sources -name '*.swift' | sort)
APP_BUNDLE = $(APP_NAME).app
EXEC_DIR = $(APP_BUNDLE)/Contents/MacOS
RES_DIR = $(APP_BUNDLE)/Contents/Resources
FRAMEWORKS = -framework SwiftUI -framework AppKit -framework Photos \
             -framework AVFoundation -framework ImageIO -framework CoreGraphics \
             -framework UniformTypeIdentifiers -framework ImageCaptureCore
FLAGS = -sdk $(SDK) $(FRAMEWORKS) -O

all: $(APP_BUNDLE)

$(APP_BUNDLE): $(SRC) Info.plist PkgInfo Makefile
	@echo "🔨 编译 $(APP_NAME)..."
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(EXEC_DIR)" "$(RES_DIR)"
	$(SWIFTC) $(FLAGS) -o "$(EXEC_DIR)/$(EXEC_NAME)" $(SRC)
	@cp Info.plist "$(APP_BUNDLE)/Contents/"
	@cp PkgInfo "$(APP_BUNDLE)/Contents/"
	@cp -R Resources/* "$(RES_DIR)/" 2>/dev/null || true
	@# 移除 quarantine 标记，使 app 可直接双击运行
	@xattr -cr "$(APP_BUNDLE)" 2>/dev/null || true
	@# 设置可执行权限
	@chmod +x "$(EXEC_DIR)/$(EXEC_NAME)"
	@# 资源复制完成后对整个 bundle 做 ad-hoc 签名，保证资源封印有效
	@codesign --force --deep --sign - "$(APP_BUNDLE)"
	@# 更新 bundle 目录时间并重新注册，避免 Finder 沿用同路径旧版本的图标缓存
	@touch "$(APP_BUNDLE)"
	@"$(LSREGISTER)" -f "$(PWD)/$(APP_BUNDLE)" 2>/dev/null || true
	@echo ""
	@echo "✅ 编译完成！"
	@echo "📦 应用位置: $(PWD)/$(APP_BUNDLE)"
	@echo "👆 双击即可运行"

run: $(APP_BUNDLE)
	open "$(APP_BUNDLE)"

clean:
	rm -rf "$(APP_BUNDLE)"

debug: FLAGS = -sdk $(SDK) $(FRAMEWORKS) -g -Onone
debug: $(APP_BUNDLE)

.PHONY: all run clean debug
