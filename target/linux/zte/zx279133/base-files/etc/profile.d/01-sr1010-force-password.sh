# Force a root password on first interactive login.
#
# The image ships with an empty root password so the owner can get in
# the first time, but leaving it empty exposes SSH/LuCI to the whole
# LAN. The stock profile.d script only prints a warning; this one does
# not hand over a shell until a password is set. It covers SSH, the
# serial console and the LuCI web terminal (all interactive ttys).
# Non-interactive sessions (ssh host command, scp, rsync) are not
# blocked, so automation and recovery keep working; failsafe mode is
# untouched as the way back in.
if [ -z "$FAILSAFE" ] && [ "$(id -u)" = 0 ] && [ -t 0 ] && [ -t 1 ] \
	&& grep -Esq '^root::' /etc/shadow; then
	cat <<'EOF'

 === SET A ROOT PASSWORD =====================================
 This router still has an empty root password. Set one now;
 the shell will not start until a password is in place.
 -------------------------------------------------------------

EOF
	while grep -Esq '^root::' /etc/shadow; do
		passwd root && break
		echo "Password not set, try again."
	done
	echo "Root password set."
fi
