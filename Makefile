# Zip Naming
KNAME ?= Zorix-6.12
CODENAME ?= haydn
DATE ?= $(shell date "+%H%M")

ZIP := $(KNAME)-$(CODENAME)-$(DATE)

EXCLUDE := Makefile stage.sh logsaver.c modules.list.msm.lahaina *.git* .github/* *.jar* *placeholder* *.md* LICENSE FUNDING.yml releasekey*

.PHONY: all stage zip clean

all: stage zip

stage:
	@bash ./stage.sh

zip:
	@test -f Image || { echo "Missing Image (run 'make stage' first)"; exit 1; }
	@test -f dtb || { echo "Missing dtb (run 'make stage' first)"; exit 1; }
	@test -f dtbo.img || { echo "Missing dtbo.img (run 'make stage' first)"; exit 1; }
	@test -f vendor_modules/modules.load || { echo "Missing vendor_modules/ (run 'make stage' first)"; exit 1; }
	@echo "Creating ZIP: $(ZIP).zip"
	@zip -r9 "$(ZIP).zip" . -q -x $(EXCLUDE)
	@if [ -f zipsigner-3.0-dexed.jar ] && [ -f releasekey.x509.pem ] && [ -f releasekey.pk8 ]; then \
		echo "Signing zip with aosp keys..."; \
		java -jar zipsigner-3.0-dexed.jar releasekey.x509.pem releasekey.pk8 "$(ZIP).zip" "$(ZIP)-signed.zip"; \
		ls -lh "$(ZIP).zip" "$(ZIP)-signed.zip"; \
	else \
		ls -lh "$(ZIP).zip"; \
	fi
	@echo "Done!"

clean:
	@rm -rf dtbo.img *dtb* Image vendor_modules *.zip*
	@echo "Cleaned Up."
