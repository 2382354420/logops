SHELL := /bin/bash

.PHONY: build up check report backup restore rotate down

build:
	./init.sh
	docker compose build web

up:
	./deploy.sh

check:
	./check.sh

report:
	./maintain.sh report

backup:
	./maintain.sh backup

restore:
	./maintain.sh restore --file "$(FILE)"

rotate:
	./maintain.sh rotate

down:
	docker compose down
