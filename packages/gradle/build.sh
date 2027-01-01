TERMUX_PKG_HOMEPAGE=https://gradle.org/
TERMUX_PKG_DESCRIPTION="Powerful build system for the JVM"
TERMUX_PKG_LICENSE="Apache-2.0"
TERMUX_PKG_MAINTAINER="@termux"
TERMUX_PKG_VERSION="1:9.9.4"
TERMUX_PKG_SRCURL="https://services.gradle.org/distributions/gradle-${TERMUX_PKG_VERSION:2}-bin.zip"
TERMUX_PKG_SHA256=b2e9488498a2495d12f499d55c9a16fc48b1961ef051d384e13276e333de9f9b
TERMUX_PKG_AUTO_UPDATE=true
TERMUX_PKG_DEPENDS="openjdk-21 | openjdk-25 | openjdk-17"
TERMUX_PKG_BUILD_IN_SRC=true
TERMUX_PKG_PLATFORM_INDEPENDENT=true

termux_step_make_install() {
	rm -f ./bin/*.bat
	rm -rf $TERMUX_PREFIX/opt/gradle
	mkdir -p $TERMUX_PREFIX/opt/gradle
	cp -r ./* $TERMUX_PREFIX/opt/gradle/
	for i in $TERMUX_PREFIX/opt/gradle/bin/*; do
		if [ ! -f "$i" ]; then
			continue
		fi
		local base="$(basename "$i")"
		if [ "$base" = "gradle" ]; then
			cat <<- EOF > "$TERMUX_PREFIX/bin/gradle"
			#!${TERMUX_PREFIX}/bin/bash
			export JAVA_HOME="\${JAVA_HOME:-${TERMUX_PREFIX}/lib/jvm/java-21-openjdk}"
			[ -d "\$JAVA_HOME" ] || export JAVA_HOME="${TERMUX_PREFIX}/lib/jvm/java-17-openjdk"
			export GRADLE_USER_HOME="\${GRADLE_USER_HOME:-${TERMUX_ANDROID_HOME}/.gradle}"
			export TMPDIR="\${TMPDIR:-${TERMUX_PREFIX}/tmp}"
			export GRADLE_OPTS="\${GRADLE_OPTS:--Xmx512m -Djava.io.tmpdir=\$TMPDIR -Dorg.gradle.daemon=false}"
			mkdir -p "\$GRADLE_USER_HOME" "\$TMPDIR"
			exec "${TERMUX_PREFIX}/opt/gradle/bin/gradle" "\$@"
			EOF
			chmod 0755 "$TERMUX_PREFIX/bin/gradle"
		else
			ln -sfr "$i" "$TERMUX_PREFIX/bin/$base"
		fi
	done
}
