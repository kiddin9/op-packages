chain adg_prerouting {
    type nat hook prerouting priority dstnat; policy accept;

__WAN_SKIP_RULE__
    iifname "lo" return
    fib daddr type local udp dport 53 redirect to :__AGH_PORT__
    fib daddr type local tcp dport 53 redirect to :__AGH_PORT__
}
