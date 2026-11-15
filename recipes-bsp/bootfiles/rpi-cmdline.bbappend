# Board kernel arguments (conf/machine/cardputer-zero.conf: CARDPUTER_CMDLINE,
# CARDPUTER_WIFI_REGDOM). Appended to CMDLINE so that the meta-raspberrypi
# variables (CMDLINE_DEBUG, CMDLINE_RNDIS, ...) stay free for the user.
CMDLINE:append:cardputer-zero = " ${CARDPUTER_CMDLINE} \
    ${@ 'cfg80211.ieee80211_regdom=' + d.getVar('CARDPUTER_WIFI_REGDOM') if d.getVar('CARDPUTER_WIFI_REGDOM') else ''}"

python () {
    import re
    if 'cardputer-zero' in (d.getVar('MACHINEOVERRIDES') or '').split(':'):
        regdom = d.getVar('CARDPUTER_WIFI_REGDOM') or ''
        if regdom and not re.fullmatch(r'[A-Z]{2}', regdom):
            bb.fatal('CARDPUTER_WIFI_REGDOM must be an upper-case ISO 3166 alpha-2 code '
                     '(e.g. "FR"), or empty; got "%s"' % regdom)
}
