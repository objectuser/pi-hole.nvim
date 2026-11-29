.PHONY: test fmt check

# Run all specs, or a subset: make test SPEC=tests/flow_spec.lua
test:
	nvim --headless -u NONE --cmd "set rtp+=." -c "luafile tests/run.lua"

fmt:
	stylua lua/ plugin/ tests/

check:
	stylua --check lua/ plugin/ tests/
	nvim --headless -u NONE --cmd "set rtp+=." -c "lua require('pi-hole')" -c "q"
