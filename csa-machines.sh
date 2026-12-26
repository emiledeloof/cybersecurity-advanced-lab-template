#!/usr/bin/env bash
# Start/stop the lab VMs without vagrant.
#   ./csa-machines.sh start [vm...]   boot headless (isprouter first: routing + DNS)
#   ./csa-machines.sh stop  [vm...]   clean shutdown (ACPI, then `ssh csa-<vm> sudo poweroff` as fallback)
#   ./csa-machines.sh status
set -uo pipefail

# boot order: routers first; stop uses the reverse order (clients before the routers they jump through)
ALL=(isprouter companyrouter homerouter dns web database wazuh employee windows-client remote-employee red)
cmd=${1:-status}; shift || true
vms=("${@:-${ALL[@]}}")

running() { VBoxManage list runningvms | grep -q "^\"$1\" "; }

case $cmd in
start)
    for vm in "${vms[@]}"; do
        if running "$vm"; then echo "$vm: already running"; continue; fi
        VBoxManage startvm "$vm" --type headless >/dev/null && echo "$vm: started"
        if [[ $vm == isprouter ]]; then sleep 10; fi   # let the router come up before the rest
    done ;;
stop)
    ordered=()   # requested VMs in reverse boot order
    for ((i=${#ALL[@]}-1; i>=0; i--)); do
        for vm in "${vms[@]}"; do [[ $vm == "${ALL[i]}" ]] && ordered+=("$vm"); done
    done
    vms=("${ordered[@]}")
    for vm in "${vms[@]}"; do
        running "$vm" && VBoxManage controlvm "$vm" acpipowerbutton && echo "$vm: ACPI shutdown sent"
    done
    sleep 30
    for vm in "${vms[@]}"; do   # Alpine VMs may ignore the ACPI button
        running "$vm" && echo "$vm: still up, trying ssh poweroff" && ssh -o ConnectTimeout=5 "csa-$vm" sudo poweroff
    done
    sleep 10
    for vm in "${vms[@]}"; do running "$vm" && echo "$vm: STILL RUNNING (VBoxManage controlvm $vm poweroff to force)"; done
    echo "done" ;;
status)
    for vm in "${ALL[@]}"; do running "$vm" && echo "$vm: running" || echo "$vm: off"; done ;;
*)
    echo "usage: $0 start|stop|status [vm...]"; exit 1 ;;
esac
