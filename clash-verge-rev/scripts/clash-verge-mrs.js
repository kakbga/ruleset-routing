function main(config) {
  config['tcp-concurrent'] = true
  config['find-process-mode'] = 'strict'
  config.dns = {
    enable: true, ipv6: true, 'cache-algorithm': 'arc',
    'enhanced-mode': 'fake-ip', 'fake-ip-range': '198.18.0.1/16',
    'fake-ip-filter': ['localhost', '+.lan', '+.local', '+.localdomain', '+.home.arpa', '+.localhost.ptlogin2.qq.com', '+.msftconnecttest.com', '+.msftncsi.com'],
    'default-nameserver': ['223.5.5.5', '223.6.6.6'],
    'nameserver': ['https://doh.pub/dns-query', 'https://dns.alidns.com/dns-query'],
    'proxy-server-nameserver': ['https://doh.pub/dns-query', 'https://dns.alidns.com/dns-query'],
    'nameserver-policy': {
      'rule-set:direct': ['https://doh.pub/dns-query', 'https://dns.alidns.com/dns-query'],
      'rule-set:private': ['https://doh.pub/dns-query', 'https://dns.alidns.com/dns-query'],
      //'rule-set:reject': ['rcode://success'],
    }
  }
  const allProxies = (config.proxies || []).map(p => p.name)
  const usable = allProxies.length > 0 ? allProxies : ['DIRECT']
  const pick = re => allProxies.filter(name => re.test(name))
  const region = nodes => nodes.length > 0 ? nodes : ['♻️ 自动选择']
  const hkPattern = /🇭🇰|(?:^|[^a-z])(?:hk|hkg|hong\s?kong|香港)(?:[^a-z]|$)/i
  const twPattern = /🇹🇼|(?:^|[^a-z])(?:tw|twn|taiwan|台湾|台北)(?:[^a-z]|$)/i
  const jpPattern = /🇯🇵|(?:^|[^a-z])(?:jp|jpn|japan|日本|大阪|东京|tokyo|osaka)(?:[^a-z]|$)/i
  const sgPattern = /🇸🇬|(?:^|[^a-z])(?:sg|sgp|singapore|新加坡|狮城)(?:[^a-z]|$)/i
  const usPattern = /🇺🇸|(?:^|[^a-z])(?:us|usa|america|united\s?states|美国)(?:[^a-z]|$)/i
  const autoGroup = {
    name: '♻️ 自动选择',
    type: 'url-test',
    url: 'http://www.gstatic.com/generate_204',
    interval: 600,
    tolerance: 50,
    proxies: usable
  }
  const fallbackGroup = {
    name: '🔄 故障转移',
    type: 'fallback',
    url: 'http://www.gstatic.com/generate_204',
    interval: 600,
    proxies: usable
  }
  const proxyGroup = {
    name: '🌐 PROXY',
    type: 'select',
    proxies: ['♻️ 自动选择', '🔄 故障转移', ...usable]
  }
  const assistantGroup = {
    name: '🤖 智能助理',
    type: 'select',
    proxies: usable
  }
  const hkGroup = {
    name: '🇭🇰 香港节点',
    type: 'select',
    proxies: region(pick(hkPattern))
  }
  const twGroup = {
    name: '🇹🇼 台湾节点',
    type: 'select',
    proxies: region(pick(twPattern))
  }
  const jpGroup = {
    name: '🇯🇵 日本节点',
    type: 'select',
    proxies: region(pick(jpPattern))
  }
  const sgGroup = {
    name: '🇸🇬 狮城节点',
    type: 'select',
    proxies: region(pick(sgPattern))
  }
  const usGroup = {
    name: '🇺🇸 美国节点',
    type: 'select',
    proxies: region(pick(usPattern))
  }
  config['proxy-groups'] = [proxyGroup, autoGroup, fallbackGroup, assistantGroup, hkGroup, twGroup, jpGroup, sgGroup, usGroup]
  // MRS 规则集基地址：clash-rules 每天自动构建并同步到 main 的 mrs/
  const MRS_BASE = 'https://raw.githubusercontent.com/kakbga/clash-rules/main/mrs/'
  // 尚未迁移到 clash-rules 的规则集仍托管在 ruleset-routing
  const RULESET_ROUTING_BASE = 'https://raw.githubusercontent.com/kakbga/ruleset-routing/main/clash-verge-rev/mrs/'
  const MRS_BASE_OVERRIDES = {
    adobe: RULESET_ROUTING_BASE,
    gtld: RULESET_ROUTING_BASE,
    telegram: RULESET_ROUTING_BASE,
  }
  // 生成 MRS 规则集（behavior: domain / ipcidr）
  const mrs = (name, behavior) => ({
    type: 'http',
    behavior,
    format: 'mrs',
    url: (MRS_BASE_OVERRIDES[name] || MRS_BASE) + name + '.mrs',
    path: './ruleset/' + name + '.mrs',
    interval: 86400
  })
  // 进程直连规则（PROCESS-NAME，classical 格式，MRS 无法表达）
  const PROCESSES = [
    'frpc', 'frpc.exe', 'frps', 'frps.exe',
    'hysteria', 'hysteria.exe', 'leaf', 'leaf.exe',
    'naive', 'naive.exe', 'privoxy', 'privoxy.exe',
    'proxifier', 'proxifier.exe', 'shadowsocks', 'shadowsocks.exe',
    'shadowsocksr', 'shadowsocksr.exe', 'sing-box', 'sing-box.exe',
    'speeder', 'speeder.exe', 'speederv2', 'speederv2.exe',
    'ss-local', 'ss-local.exe', 'sslocal', 'sslocal.exe',
    'tailscale', 'tailscale.exe', 'tailscaled', 'tailscaled.exe',
    'io.tailscale.ipn.macsys.network-extension', 'io.tailscale.ipn.macos.network-extension', 'tinyvpn', 'tinyvpn.exe',
    'trojan', 'trojan.exe', 'trojan-go', 'trojan-go.exe',
    'tuic', 'tuic.exe', 'tuic-client', 'tuic-client.exe',
    'udp2raw', 'udp2raw.exe', 'udp2raw_mp', 'udp2raw_mp.exe',
    'v2ray', 'v2ray.exe', 'xray', 'xray.exe',
    'zerotier-one', 'zerotier-one.exe', 'zerotier-one_x64.exe', 'Surge',
    'Surge 2', 'Surge 3', 'Surge 4', 'Surge%202',
    'Surge%203', 'Surge%204', 'BitComet', 'BitComet.exe',
    'BitComet_x64.exe', 'DownloadService', 'DownloadSDKServer.exe', 'Folx',
    'NeatDM', 'NeatDM.exe', 'NetTransport', 'NetTransport.exe',
    'Thunder', 'Thunder.exe', 'ThunderVIP.exe', 'Transmission',
    'WebTorrent', 'WebTorrent.exe', 'aria2', 'aria2.exe',
    'aria2c', 'aria2c.exe', 'fdm', 'fdm.exe',
    'qBittorrent', 'qbittorrent.exe', 'qbittorrent-nox', 'transmission-daemon',
    'transmission-daemon.exe', 'transmission-qt.exe', 'uTorrent', 'uTorrent.exe',
    'xdm', 'xdm.exe', 'xdman', 'xdman.exe',
  ]

  config['rule-providers'] = {
    applications: {
      type: 'inline',
      behavior: 'classical',
      payload: PROCESSES.map(n => `PROCESS-NAME,${n}`)
    },
    private: mrs('private', 'domain'),
    lancidr: mrs('lancidr', 'ipcidr'),
    adobe: mrs('adobe', 'domain'),
    ai: mrs('ai', 'domain'),
    telegram: mrs('telegram', 'domain'),
    tiktok: mrs('tiktok', 'domain'),
    gtld: mrs('gtld', 'domain'),
    steamcn: mrs('steamcn', 'domain'),
    applecn: mrs('applecn', 'domain'),
    icloud: mrs('icloud', 'domain'),
    direct: mrs('direct', 'domain'),
    cncidr: mrs('cncidr', 'ipcidr'),
    proxy: mrs('proxy', 'domain'),
    // reject: mrs('reject', 'domain')
  }
  config.rules = [
    'RULE-SET,private,DIRECT',
    'RULE-SET,lancidr,DIRECT,no-resolve',
    'RULE-SET,applications,DIRECT',
    'RULE-SET,adobe,REJECT',
    //'RULE-SET,reject,REJECT',
    'RULE-SET,ai,🤖 智能助理',
    'RULE-SET,gtld,🌐 PROXY',
    'RULE-SET,telegram,🌐 PROXY',
    'RULE-SET,tiktok,🌐 PROXY',
    'RULE-SET,steamcn,DIRECT',
    'RULE-SET,applecn,DIRECT',
    'RULE-SET,icloud,DIRECT',
    'RULE-SET,direct,DIRECT',
    'RULE-SET,cncidr,DIRECT,no-resolve',
    'RULE-SET,proxy,🌐 PROXY',
    'MATCH,🌐 PROXY'
  ]
  return config
}
