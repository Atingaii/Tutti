import Foundation

/// Where a link's site icon comes from: Google's favicon service, asked with the site's host
/// alone (falling back to its registrable domain when the host is a subdomain), and only for a
/// registrable name under a public suffix of the internet, so an address, a name on a local
/// network or a link's path never reaches Google.
public enum SiteIcon {
  /// At 64 px Google picks a site's larger icon, which mostly has a background of its own and
  /// reads on a dark theme too.
  static let size = 64

  /// The host a link's icon is asked for, lowercased and without a final dot; nil for a link
  /// that is not http or https, carries a user, or names an address, bare public suffix or a
  /// host outside the internet's top-level domains, as `localhost`, `printer.local` or
  /// `wiki.internal`.
  public static func site(of link: URL) -> String? {
    sites(of: link).first
  }

  /// The registrable domain (eTLD+1) of `host`, lowercased and without a final dot; nil when
  /// `host` is not a valid public domain name under an ICANN public suffix (such as an IP
  /// address, a local name, or a bare public suffix like `co.uk`).
  public static func registrableDomain(of host: String) -> String? {
    guard let normalized = normalizedHost(host) else { return nil }
    return registrableDomain(ofNormalizedHost: normalized)
  }

  /// The hosts to try for a link's icon, in order: its full host, followed by its registrable
  /// domain when the host is a subdomain of it. Empty for links whose host is not allowed.
  public static func sites(of link: URL) -> [String] {
    guard let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return [] }
    guard link.user(percentEncoded: true) == nil, link.password(percentEncoded: true) == nil else { return [] }
    guard let rawHost = link.host(percentEncoded: true), let host = normalizedHost(rawHost),
      let registrable = registrableDomain(ofNormalizedHost: host)
    else { return [] }
    return registrable == host ? [host] : [host, registrable]
  }

  /// The service's address for a validated site host; nil when `site` is not a registrable public
  /// host.
  public static func serviceURL(forSite site: String) -> URL? {
    guard let host = normalizedHost(site), registrableDomain(ofNormalizedHost: host) != nil else { return nil }
    return buildServiceURL(domain: host)
  }

  /// The service's addresses to try for a link's site, in order: the full host first, followed by
  /// its registrable domain when the host is a subdomain of it. Empty where `site(of:)` is nil.
  public static func serviceURLs(for link: URL) -> [URL] {
    sites(of: link).compactMap(buildServiceURL(domain:))
  }

  /// The primary service address for a link's site; nil where `site(of:)` is.
  public static func serviceURL(for link: URL) -> URL? {
    serviceURLs(for: link).first
  }

  private static func buildServiceURL(domain: String) -> URL? {
    var parts = URLComponents()
    parts.scheme = "https"
    parts.host = "www.google.com"
    parts.path = "/s2/favicons"
    parts.queryItems = [URLQueryItem(name: "domain", value: domain), URLQueryItem(name: "sz", value: String(size))]
    return parts.url
  }

  private static func normalizedHost(_ rawHost: String) -> String? {
    var host = rawHost.lowercased()
    if host.hasSuffix(".") { host.removeLast() }
    return host.isEmpty ? nil : host
  }

  private static func registrableDomain(ofNormalizedHost host: String) -> String? {
    let labels = host.split(separator: ".", omittingEmptySubsequences: false)
    // An IPv4 address ends in a number and an IPv6 one has colons, which no name does.
    guard labels.count >= 2, labels.allSatisfy(isLabel), let last = labels.last,
      topLevelDomains.contains(String(last))
    else { return nil }
    let twoPartSuffix = "\(labels[labels.count - 2]).\(last)"
    let suffixCount = multiPartPublicSuffixes.contains(twoPartSuffix) ? 2 : 1
    guard labels.count > suffixCount else { return nil }
    return labels[(labels.count - suffixCount - 1)...].joined(separator: ".")
  }

  private static func isLabel(_ label: Substring) -> Bool {
    (1...63).contains(label.count) && label.first != "-" && label.last != "-"
      && label.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
  }

  /// Common ICANN multi-part public suffixes so subdomain fallback stops at the registrable
  /// domain (for example `example.co.uk` or `example.com.cn`) instead of the suffix itself.
  static let multiPartPublicSuffixes = Set(
    """
    ac.ae ac.at ac.bd ac.cn ac.cr ac.cy ac.fj ac.il ac.im ac.in ac.ir ac.jp ac.ke ac.kr ac.lk ac.ma ac.me
    ac.mu ac.mz ac.ni ac.nz ac.pr ac.rs ac.th ac.tz ac.ug ac.uk ac.vn ac.za ac.zm ac.zw ad.jp ah.cn asn.au
    asn.lv asso.dz asso.fr av.tr bel.tr biz.az biz.fj biz.id biz.ni biz.pk biz.pl biz.pr biz.tr biz.tt biz.vn
    biz.zm bj.cn co.ae co.ag co.ao co.at co.bw co.cl co.cr co.gg co.id co.il co.im co.in co.ir co.je co.jp
    co.ke co.kr co.lc co.ma co.me co.mu co.mz co.na co.ni co.nz co.om co.rs co.th co.tt co.tz co.ug co.uk
    co.uz co.ve co.vi co.za co.zm co.zw com.ag com.ai com.al com.ar com.au com.az com.bd com.bh com.bm com.bn
    com.bo com.br com.by com.bz com.cn com.co com.cy com.do com.dz com.ec com.ee com.eg com.es com.et com.fj
    com.fr com.ge com.gh com.gi com.gr com.gt com.hk com.hn com.hr com.im com.iq com.jm com.jo com.kh com.kw
    com.ky com.kz com.lb com.lc com.lk com.lv com.ly com.mk com.mm com.mo com.mt com.mu com.mx com.my com.na
    com.ng com.ni com.np com.om com.pa com.pe com.ph com.pk com.pl com.pr com.ps com.pt com.py com.qa com.ro
    com.sa com.sc com.sg com.sv com.tn com.tr com.tt com.tw com.ua com.ug com.uy com.uz com.vc com.ve com.vi
    com.vn com.ye com.zm cq.cn ed.ao ed.cr ed.jp edu.al edu.ar edu.au edu.az edu.bd edu.bh edu.bm edu.bn
    edu.bo edu.br edu.bz edu.cn edu.co edu.do edu.dz edu.ec edu.ee edu.eg edu.es edu.et edu.ge edu.gh edu.gi
    edu.gr edu.gt edu.hk edu.hn edu.in edu.iq edu.jm edu.jo edu.kh edu.kw edu.ky edu.kz edu.lb edu.lc edu.lk
    edu.lv edu.ly edu.me edu.mk edu.mm edu.mo edu.mt edu.mx edu.my edu.ng edu.ni edu.np edu.om edu.pa edu.pe
    edu.ph edu.pk edu.pl edu.pr edu.ps edu.pt edu.py edu.qa edu.rs edu.sa edu.sc edu.sg edu.sv edu.tr edu.tt
    edu.tw edu.ua edu.uy edu.vc edu.ve edu.vn edu.ye edu.za edu.zm fj.cn gd.cn gen.in gen.nz gen.tr go.cr
    go.id go.jp go.ke go.kr go.th go.tz go.ug gob.ar gob.cl gob.do gob.ec gob.es gob.gt gob.hn gob.mx gob.ni
    gob.pa gob.pe gob.pk gob.sv gob.ve gouv.fr gov.ae gov.al gov.ar gov.au gov.az gov.bd gov.bh gov.bm gov.bn
    gov.br gov.by gov.bz gov.cl gov.cn gov.co gov.cy gov.do gov.dz gov.ec gov.ee gov.eg gov.et gov.fj gov.ge
    gov.gh gov.gi gov.gr gov.hk gov.il gov.in gov.iq gov.ir gov.jm gov.jo gov.kh gov.kw gov.ky gov.kz gov.lb
    gov.lc gov.lk gov.lv gov.ly gov.ma gov.me gov.mk gov.mm gov.mo gov.mu gov.my gov.mz gov.ng gov.np gov.om
    gov.ph gov.pk gov.pl gov.pr gov.ps gov.pt gov.py gov.qa gov.rs gov.sa gov.sc gov.sg gov.tn gov.tr gov.tt
    gov.tw gov.ua gov.uk gov.vc gov.ve gov.vn gov.ye gov.za gov.zm gov.zw govt.nz gr.jp gs.cn gub.uy gv.ao
    gv.at gx.cn gz.cn ha.cn hb.cn he.cn hi.cn hk.cn hl.cn hn.cn id.au id.ir id.lv id.ly idv.hk idv.tw in.rs
    in.th in.ua ind.br ind.in info.ke info.ni info.pl info.pr info.ro info.tr info.tt info.tz info.vn int.ar
    int.az int.bo int.ni int.pt int.vn jl.cn js.cn jx.cn k12.ec k12.il k12.tr k12.vi kiev.ua kyiv.ua lg.jp
    ln.cn ltd.cy ltd.gi ltd.uk me.ke me.tz me.uk med.ec med.ly med.om med.pa med.sa mil.ar mil.az mil.bd
    mil.bo mil.br mil.by mil.cl mil.cn mil.co mil.cy mil.do mil.ec mil.eg mil.fj mil.gh mil.gt mil.hn mil.id
    mil.in mil.iq mil.jo mil.kr mil.lv mil.my mil.mz mil.ng mil.ni mil.np mil.nz mil.pe mil.ph mil.py mil.qa
    mil.tr mil.tw mil.tz mil.uy mil.vc mil.ve mil.ye mil.za mil.zm mil.zw mo.cn mod.gi my.id name.eg name.hr
    name.my name.ng name.pr name.qa name.tr name.tt name.vn ne.jp ne.ke ne.kr ne.tz ne.ug net.ae net.ag
    net.ai net.al net.ar net.au net.az net.bd net.bh net.bm net.bn net.bo net.br net.bz net.cn net.co net.cy
    net.do net.dz net.ec net.eg net.et net.fj net.ge net.gg net.gr net.gt net.hk net.hn net.id net.il net.im
    net.in net.iq net.ir net.je net.jm net.jo net.kh net.kw net.ky net.kz net.lb net.lc net.lk net.lv net.ly
    net.me net.mk net.mm net.mo net.mt net.mu net.mx net.my net.mz net.ng net.ni net.np net.nz net.om net.pa
    net.pe net.ph net.pk net.pl net.pr net.ps net.pt net.py net.qa net.sa net.sc net.sg net.th net.tn net.tr
    net.tt net.tw net.ua net.uk net.uy net.uz net.vc net.ve net.vi net.vn net.ye net.za net.zm nhs.uk nic.in
    nm.cn nom.co nom.es nom.fr nom.ni nom.pa nom.pe nom.ro nom.za nome.pt nx.cn or.at or.cr or.id or.jp or.ke
    or.kr or.mu or.th or.tz or.ug org.ae org.ag org.ai org.al org.ar org.au org.az org.bd org.bh org.bm
    org.bn org.bo org.br org.bw org.bz org.cn org.co org.cy org.do org.dz org.ec org.ee org.eg org.es org.et
    org.fj org.ge org.gg org.gh org.gi org.gr org.gt org.hk org.hn org.il org.im org.in org.iq org.ir org.je
    org.jm org.jo org.kh org.kw org.ky org.kz org.lb org.lc org.lk org.lv org.ly org.ma org.me org.mk org.mm
    org.mo org.mt org.mu org.mx org.my org.mz org.na org.ng org.ni org.np org.nz org.om org.pa org.pe org.ph
    org.pk org.pl org.pr org.ps org.pt org.py org.qa org.ro org.rs org.sa org.sc org.se org.sg org.sv org.tn
    org.tr org.tt org.tw org.ua org.ug org.uk org.uy org.uz org.vc org.ve org.vi org.vn org.ye org.za org.zm
    org.zw pe.kr plc.uk pol.dz pol.tr police.uk pp.az pp.se press.cy press.ma press.se pro.az pro.cy pro.ec
    pro.fj pro.pr pro.tt pro.vn qh.cn re.kr sc.cn sch.ae sch.id sch.ir sch.jo sch.lk sch.ly sch.ng sch.qa
    sch.sa sch.zm school.nz sd.cn sh.cn sn.cn sx.cn tj.cn tm.cy tm.fr tm.ro tm.se tw.cn web.id web.ni web.pk
    web.tr web.ve web.za xj.cn xz.cn yn.cn zj.cn
    """.split(whereSeparator: \.isWhitespace).map(String.init))

  /// IANA's list of top-level domains, version 2026110800, without `arpa`, which names addresses
  /// and home networks (`home.arpa`) rather than sites.
  static let topLevelDomains = Set(
    """
    aaa aarp abb abbott abbvie abc able abogado abudhabi ac academy accenture accountant accountants aco
    actor ad ads adult ae aeg aero aetna af afl africa ag agakhan agency ai aig airbus airforce airtel akdn
    al alibaba alipay allfinanz allstate ally alsace alstom am amazon americanexpress americanfamily amex
    amfam amica amsterdam analytics android anquan anz ao aol apartments app apple aq aquarelle ar arab
    aramco archi army art arte as asda asia associates at athleta attorney au auction audi audible
    audio auspost author auto autos aw aws ax axa az azure ba baby baidu banamex band bank bar barcelona
    barclaycard barclays barefoot bargains baseball basketball bauhaus bayern bb bbc bbt bbva bcg bcn bd be
    beats beauty beer berlin best bestbuy bet bf bg bh bharti bi bible bid bike bing bingo bio biz bj black
    blackfriday blockbuster blog bloomberg blue bm bms bmw bn bnpparibas bo boats boehringer bofa bom bond
    boo book booking bosch bostik boston bot boutique box br bradesco bridgestone broadway broker brother
    brussels bs bt build builders business buy buzz bv bw by bz bzh ca cab cafe cal call calvinklein cam
    camera camp canon capetown capital capitalone car caravan cards care career careers cars casa case cash
    casino cat catering catholic cba cbn cbre cc cd center ceo cern cf cfa cfd cg ch chanel channel charity
    chase chat cheap chintai christmas chrome church ci cipriani circle cisco citadel citi citic city ck cl
    claims cleaning click clinic clinique clothing cloud club clubmed cm cn co coach codes coffee college
    cologne com commbank community company compare computer comsec condos construction consulting contact
    contractors cooking cool coop corsica country coupon coupons courses cpa cr credit creditcard
    creditunion cricket crown crs cruise cruises cu cuisinella cv cw cx cy cymru cyou cz dad dance data date
    dating datsun day dclk dds de deal dealer deals degree delivery dell deloitte delta democrat dental
    dentist desi design dev dhl diamonds diet digital direct directory discount discover dish diy dj dk dm
    dnp do docs doctor dog domains dot download drive dtv dubai dupont durban dvag dvr dz earth eat ec eco
    edeka edu education ee eg email emerck energy engineer engineering enterprises epson equipment er
    ericsson erni es esq estate et eu eurovision eus events exchange expert exposed express extraspace fage
    fail fairwinds faith family fan fans farm farmers fashion fast fedex feedback ferrari ferrero fi
    fidelity fido film final finance financial fire firestone firmdale fish fishing fit fitness fj fk flickr
    flights flir florist flowers fly fm fo foo food football ford forex forsale forum foundation fox fr free
    fresenius frl frogans frontier ftr fujitsu fun fund furniture futbol fyi ga gal gallery gallo gallup
    game games gap garden gay gb gbiz gd gdn ge gea gent genting george gf gg ggee gh gi gift gifts gives
    giving gl glass gle global globo gm gmail gmbh gmo gmx gn godaddy gold goldpoint golf goodyear goog
    google gop got gov gp gq gr grainger graphics gratis green gripe grocery group gs gt gu gucci guge guide
    guitars guru gw gy hair hamburg hangout haus hbo hdfc hdfcbank health healthcare help here hermes hiphop
    hisamitsu hitachi hiv hk hkt hm hn hockey holdings holiday homedepot homegoods homes homesense honda
    horse hospital host hosting hot hotels hotmail house how hr hsbc ht hu hughes hyatt hyundai ibm icbc ice
    icu id ie ieee ifm ikano il im imamat imdb immo immobilien in inc industries infiniti info ing ink
    institute insurance insure int international intuit investments io ipiranga iq ir irish is ismaili ist
    istanbul it itau itv jaguar java jcb je jeep jetzt jewelry jio jll jm jmp jnj jo jobs joburg jot joy jp
    jpmorgan jprs juegos kaufen kddi ke kerryhotels kerryproperties kfh kg kh ki kia kids kim kindle kitchen
    kiwi km kn koeln komatsu kosher kp kpmg kpn kr krd kred kuokgroup kw ky kyoto kz la lacaixa lamborghini
    lamer land landrover lanxess lasalle lat latino latrobe law lawyer lb lc lds lease leclerc lefrak legal
    lego lexus lgbt li lidl life lifeinsurance lifestyle lighting like lilly limited limo lincoln link live
    living lk llc llp loan loans locker locus lol london lotte lotto love lpl lplfinancial lr ls lt ltd ltda
    lu lundbeck luxe luxury lv ly ma madrid maif maison makeup man management mango map market marketing
    markets marriott marshalls mattel mba mc mckinsey md me med media meet melbourne meme memorial men menu
    merck merckmsd mg mh miami microsoft mil mini mint mit mitsubishi mk ml mlb mls mm mma mn mo mobi mobile
    moda moe moi mom monash money monster mormon mortgage moscow moto motorcycles mov movie mp mq mr ms msd
    mt mtn mtr mu museum music mv mw mx my mz na nab nagoya name navy nba nc ne nec net netbank netflix
    network neustar new news next nextdirect nexus nf nfl ng ngo nhk ni nico nike nikon ninja nissan nissay
    nl no nokia norton now nowruz nowtv np nr nra nrw ntt nu nyc nz obi observer office okinawa olayan
    olayangroup ollo om omega one ong onl online ooo open oracle orange org organic origins osaka otsuka ott
    ovh pa page panasonic paris pars partners parts party pay pccw pe pet pf pfizer pg ph pharmacy phd
    philips phone photo photography photos physio pics pictet pictures pid pin ping pink pioneer pizza pk pl
    place play playstation plumbing plus pm pn pnc pohl poker politie porn post pr praxi press prime pro
    prod productions prof progressive promo properties property protection pru prudential ps pt pub pw pwc
    py qa qpon quebec quest racing radio re read realestate realtor realty recipes red redumbrella rehab
    reise reisen reit reliance ren rent rentals repair report republican rest restaurant review reviews
    rexroth rich richardli ricoh ril rio rip ro rocks rodeo rogers room rs rsvp ru rugby ruhr run rw rwe
    ryukyu sa saarland safe safety sakura sale salon samsclub samsung sandvik sandvikcoromant sanofi sap
    sarl sas save saxo sb sbi sbs sc scb schaeffler schmidt scholarships school schule schwarz science scot
    sd se search seat secure security seek select sener services seven sew sex sexy sfr sg sh shangrila
    sharp shell shia shiksha shoes shop shopping shouji show si silk sina singles site sj sk ski skin sky
    skype sl sling sm smart smile sn sncf so soccer social softbank software sohu solar solutions song sony
    soy spa space sport spot sr srl ss st stada staples star statebank statefarm stc stcgroup stockholm
    storage store stream studio study style su sucks supplies supply support surf surgery suzuki sv swatch
    swiss sx sy sydney systems sz tab taipei talk taobao target tatamotors tatar tattoo tax taxi tc tci td
    tdk team tech technology tel temasek tennis teva tf tg th thd theater theatre tiaa tickets tienda tips
    tires tirol tj tjmaxx tjx tk tkmaxx tl tm tmall tn to today tokyo tools top toray toshiba total tours
    town toyota toys tr trade trading training travel travelers travelersinsurance trust trv tt tube tui
    tunes tushu tv tvs tw tz ua ubank ubs ug uk unicom university uno uol ups us uy uz va vacations vana
    vanguard vc ve vegas ventures verisign versicherung vet vg vi viajes video vig viking villas vin vip
    virgin visa vision viva vivo vlaanderen vn vodka volvo vote voting voto voyage vu wales walmart walter
    wang wanggou watch watches weather weatherchannel web webcam weber website wed wedding weibo weir wf
    whoswho wien wiki williamhill win windows wine winners wme woodside work works world wow ws wtc wtf xbox
    xerox xihuan xin xn--11b4c3d xn--1ck2e1b xn--1qqw23a xn--2scrj9c xn--30rr7y xn--3bst00m xn--3ds443g
    xn--3e0b707e xn--3hcrj9c xn--3pxu8k xn--42c2d9a xn--45br5cyl xn--45brj9c xn--45q11c xn--4dbrk0ce
    xn--4gbrim xn--54b7fta0cc xn--55qw42g xn--55qx5d xn--5su34j936bgsg xn--5tzm5g xn--6frz82g xn--6qq986b3xl
    xn--80adxhks xn--80ao21a xn--80aqecdr1a xn--80asehdb xn--80aswg xn--8y0a063a xn--90a3ac xn--90ae
    xn--90ais xn--9dbq2a xn--9et52u xn--9krt00a xn--b4w605ferd xn--bck1b9a5dre4c xn--c1avg xn--c2br7g
    xn--cck2b3b xn--cckwcxetd xn--cg4bki xn--clchc0ea0b2g2a9gcd xn--czr694b xn--czrs0t xn--czru2d
    xn--d1acj3b xn--d1alf xn--e1a4c xn--eckvdtc9d xn--efvy88h xn--fct429k xn--fhbei xn--fiq228c5hs
    xn--fiq64b xn--fiqs8s xn--fiqz9s xn--fjq720a xn--flw351e xn--fpcrj9c3d xn--fzc2c9e2c xn--fzys8d69uvgm
    xn--g2xx48c xn--gckr3f0f xn--gecrj9c xn--gk3at1e xn--h2breg3eve xn--h2brj9c xn--h2brj9c8c xn--hxt814e
    xn--i1b6b1a6a2e xn--imr513n xn--io0a7i xn--j1aef xn--j1amh xn--j6w193g xn--jlq480n2rg xn--jvr189m
    xn--kcrx77d1x4a xn--kprw13d xn--kpry57d xn--kput3i xn--l1acc xn--lgbbat1ad8j xn--mgb9awbf xn--mgba3a3ejt
    xn--mgba3a4f16a xn--mgba7c0bbn0a xn--mgbaam7a8h xn--mgbab2bd xn--mgbah1a3hjkrd xn--mgbai9azgqp6j
    xn--mgbayh7gpa xn--mgbbh1a xn--mgbbh1a71e xn--mgbc0a9azcg xn--mgbca7dzdo xn--mgbcpq6gpa1a
    xn--mgberp4a5d4ar xn--mgbgu82a xn--mgbi4ecexp xn--mgbpl2fh xn--mgbt3dhd xn--mgbtx2b xn--mgbx4cd0ab
    xn--mix891f xn--mk1bu44c xn--mxtq1m xn--ngbc5azd xn--ngbe9e0a xn--ngbrx xn--node xn--nqv7f
    xn--nqv7fs00ema xn--nyqy26a xn--o3cw4h xn--ogbpf8fl xn--otu796d xn--p1acf xn--p1ai xn--pgbs0dh
    xn--pssy2u xn--q7ce6a xn--q9jyb4c xn--qcka1pmc xn--qxa6a xn--qxam xn--rhqv96g xn--rovu88b xn--rvc1e0am3e
    xn--s9brj9c xn--ses554g xn--t60b56a xn--tckwe xn--tiq49xqyj xn--unup4y xn--vermgensberater-ctb
    xn--vermgensberatung-pwb xn--vhquv xn--vuq861b xn--w4r85el8fhu5dnra xn--w4rs40l xn--wgbh1c xn--wgbl6a
    xn--xhq521b xn--xkc2al3hye2a xn--xkc2dl3a5ee0h xn--y9a3aq xn--yfro4i67o xn--ygbi2ammx xn--zfr164b xxx
    xyz yachts yahoo yamaxun yandex ye yodobashi yoga yokohama you youtube yt yun za zappos zara zero zip zm
    zone zuerich zw
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
