.PHONY: test ui extended prepare gemini-live $(parts)
prepare:
	bash Tools/prepare.sh
# Each part stands alone, so they run side by side.
parts := Flight/policy Flight/Session Flight/Screens Flight/receipts Flight/Startup Route/run Gemini/finder Gemini/session
test:
	@$(MAKE) --no-print-directory -j8 $(parts)
$(parts):
	@bash Tests/$@.sh
ui:
	bash Tests/Flight/run.sh
extended:
	bash Tests/Flight/Assets.sh
	bash Tests/Flight/Applications.sh
	bash Tests/Flight/NativeImage.sh
	bash Tests/Flight/NativeReach.sh
# Opt-in. Uses the key in GEMINI_API_KEY and an invented phone. May cost a few cents.
gemini-live:
	bash Tests/Gemini/live.sh
