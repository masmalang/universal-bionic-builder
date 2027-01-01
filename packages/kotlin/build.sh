TERMUX_PKG_HOMEPAGE=https://kotlinlang.org/
TERMUX_PKG_DESCRIPTION="The Kotlin Programming Language"
TERMUX_PKG_LICENSE="Apache-2.0"
TERMUX_PKG_MAINTAINER="@termux"
TERMUX_PKG_VERSION="2.5.0"
TERMUX_PKG_SRCURL="https://github.com/JetBrains/kotlin/releases/download/v${TERMUX_PKG_VERSION}/kotlin-compiler-${TERMUX_PKG_VERSION}.zip"
TERMUX_PKG_SHA256=eed3e0c994d7588d27f74e80c5623a97118006d78ed2c5bb756af97903815a27
TERMUX_PKG_AUTO_UPDATE=true
TERMUX_PKG_DEPENDS="openjdk-21"
TERMUX_PKG_BUILD_IN_SRC=true
TERMUX_PKG_PLATFORM_INDEPENDENT=true

termux_step_make_install() {
	rm -f ./bin/*.bat
	rm -rf $TERMUX_PREFIX/opt/kotlin
	mkdir -p $TERMUX_PREFIX/opt/kotlin
	cp -r ./* $TERMUX_PREFIX/opt/kotlin/
	for i in $TERMUX_PREFIX/opt/kotlin/bin/*; do
		if [ ! -f "$i" ]; then
			continue
		fi
		local base="$(basename "$i")"
		cat <<- EOF > "$TERMUX_PREFIX/bin/$base"
		#!${TERMUX_PREFIX}/bin/bash
		export JAVA_HOME="\${JAVA_HOME:-${TERMUX_PREFIX}/lib/jvm/java-21-openjdk}"
		[ -d "\$JAVA_HOME" ] || export JAVA_HOME="${TERMUX_PREFIX}/lib/jvm/java-17-openjdk"
		export TMPDIR="\${TMPDIR:-${TERMUX_PREFIX}/tmp}"
		export JAVA_OPTS="\${JAVA_OPTS:--Xmx512m -Djava.io.tmpdir=\$TMPDIR}"
		mkdir -p "\$TMPDIR"
		exec "${TERMUX_PREFIX}/opt/kotlin/bin/$base" "\$@"
		EOF
		chmod 0755 "$TERMUX_PREFIX/bin/$base"
	done
}
