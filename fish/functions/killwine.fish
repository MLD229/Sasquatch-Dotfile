function killwine
    wineserver -k
    sleep 2
    # -u (id -u) : ne viser que ses propres processus, comme les scripts/
    # (zone 7). Le motif reste large à dessein : c'est un bouton panique.
    pkill -9 -u (id -u) -f 'PlariumPlay|wine|winedevice.exe|services.exe|plugplay.exe|svchost.exe|explorer.exe|rpcss.exe'
end
