.PHONY: up check demo reset record down lint test

## up: build the cluster the evening before (Colima k3s, images, Envoy Gateway, Keycloak, base routes)
up:
	scripts/up.sh

## check: green/red preflight right before the talk
check:
	scripts/check.sh

## demo: the stage script; DEMO_AUTO=1 runs it without key presses
demo:
	scripts/demo.sh

## reset: back to the starting state of act 1
reset:
	scripts/reset.sh

## record: re-record the offline fallback of a full run; a failed run keeps the old recording
record: reset
	asciinema rec --overwrite --return --window-size 120x36 -c 'DEMO_AUTO=1 DEMO_DELAY=3 scripts/demo.sh' recording/demo.cast.tmp
	mv recording/demo.cast.tmp recording/demo.cast
	scripts/reset.sh

## down: stop the Colima profile
down:
	bash -c '. scripts/lib.sh && colima stop -p "$$PROFILE"' 

## lint: shell errors are found before the stage, not on it
lint:
	shellcheck scripts/*.sh tests/*.sh

## test: lint, then the acceptance tests against the running cluster
test: lint
	@for t in tests/test-*.sh; do bash $$t || exit 1; done
