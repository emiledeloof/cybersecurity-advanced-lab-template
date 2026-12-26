#!/bin/bash
# Lesson 8: manual IPsec (ESP, tunnel mode, static keys) between homerouter and companyrouter.
#   sudo ./ipsec-tunnel.sh homerouter|companyrouter [oneway|both|off]
# oneway = only home -> company encrypted (lab step 1), both = both directions (endgame).
# Not persistent: rerun after a reboot.
set -euo pipefail
role=${1:?homerouter|companyrouter}; mode=${2:-both}

HOME_GW=192.168.62.42;  HOME_LAN=172.10.10.0/24
COMP_GW=192.168.62.253; COMP_LAN=172.30.0.0/16
SPI7=0x007; ENCKEY7=0x9dcfe7da36a05b0307ef7661d6733375a813111bf84482a5   # home -> company
SPI8=0x008; ENCKEY8=0x6703ca84b1e9067f8ac2be08edfdb8de0713194cabf1cb11   # company -> home   (keys: dd if=/dev/random count=24 bs=1 | xxd -ps)

ip xfrm policy flush
ip xfrm state flush
[[ $mode == off ]] && { echo "IPsec off"; exit 0; }

# SAs (the keys): identical on both routers
ip xfrm state add src $HOME_GW dst $COMP_GW proto esp spi $SPI7 mode tunnel enc aes $ENCKEY7
[[ $mode == both ]] && ip xfrm state add src $COMP_GW dst $HOME_GW proto esp spi $SPI8 mode tunnel enc aes $ENCKEY8

# SPs (which traffic): out = encrypt, fwd/in = must have been decrypted (forwarded / for the router itself)
if [[ $role == homerouter ]]; then
    ip xfrm policy add src $HOME_LAN dst $COMP_LAN dir out tmpl src $HOME_GW dst $COMP_GW proto esp spi $SPI7 mode tunnel
    if [[ $mode == both ]]; then
        for d in fwd in; do
            ip xfrm policy add src $COMP_LAN dst $HOME_LAN dir $d tmpl src $COMP_GW dst $HOME_GW proto esp mode tunnel
        done
    fi
else
    for d in fwd in; do
        ip xfrm policy add src $HOME_LAN dst $COMP_LAN dir $d tmpl src $HOME_GW dst $COMP_GW proto esp mode tunnel
    done
    [[ $mode == both ]] && ip xfrm policy add src $COMP_LAN dst $HOME_LAN dir out tmpl src $COMP_GW dst $HOME_GW proto esp spi $SPI8 mode tunnel
fi
ip xfrm state; ip xfrm policy | grep -E "^src|dir"
