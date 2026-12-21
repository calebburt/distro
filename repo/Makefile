.PHONY = serve

serve: out/
	cd out
	python3 -m http.server

out:
	mkdir out
	echo "Totally built all the packages!"

tool/pkgbuild tool/packages &: vendor/packages
	mkdir -p tool
	cd vendor/packages && make packages && make pkgbuild && cp packages pkgbuild ../../tool/   

vendor/packages:
	mkdir -p vendor
	git submodule add https://github.com/calebburt/packages vendor/packages