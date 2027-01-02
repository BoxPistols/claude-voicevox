// YouTubeのページの中で動く部分。「この声で聴く」が入っている間と、アプリから呼ばれたときだけ働く。
//
// 動画と音声のデータには触らず、ページの作りも変えない。人が画面で行う操作
// (音の大きさ、速さ、再生と停止、位置の移動、字幕の表示) を代わりに行い、今の様子を返す。
(() => {
  'use strict'
  if (window.koekae) return

  // 画面に出ている再生プレーヤー。一覧にマウスを乗せたときの試し再生は対象にしない
  const player = () => [...document.querySelectorAll('#movie_player, #shorts-player')]
    .find((element) => element.getClientRects().length > 0)
  const video = () => player()?.querySelector('video')
  const isAdvert = () => Boolean(player()?.matches('.ad-showing, .ad-interrupting'))
  const details = () => player()?.getPlayerResponse?.()
  const captionTracks = () => details()?.captions?.playerCaptionsTracklistRenderer?.captionTracks ?? []

  const isPhone = /iPhone/.test(navigator.userAgent)

  // 開いている動画。広告の間はプレーヤーが広告の情報を返すことがあるため、アドレスを先に見る
  let opened = null
  const videoID = () => {
    if (!video()) return null
    const { pathname, searchParams } = new URL(location.href)
    if (pathname === '/watch') return (opened = searchParams.get('v'))
    if (pathname.startsWith('/shorts/')) return (opened = pathname.split('/')[2])
    const id = details()?.videoDetails?.videoId ?? null // 小さい画面で見続けているとき
    // 携帯向けの一覧では、選んでいない動画の試し再生が勝手に始まる。開いた動画だけを対象にする
    return isPhone && id !== opened ? null : id
  }

  // MARK: 字幕

  // 字幕の取得には、プレーヤーが動画ごとに作る印 (pot) が要ることが多い。要る動画は、字幕のアドレスで分かる
  const needsPermit = (url) => url.searchParams.getAll('exp').some((value) => /xp[ev]/.test(value))

  // プレーヤーが字幕を取りに行ったときのアドレスを、ブラウザの通信の記録から見つける
  const requests = new Map()
  const remember = (address) => {
    if (!address?.includes('/api/timedtext')) return
    const url = new URL(address, location.href)
    if (url.searchParams.get('pot')) requests.set(url.searchParams.get('v'), url)
  }
  new PerformanceObserver((list) => list.getEntries().forEach((entry) => remember(entry.name)))
    .observe({ type: 'resource', buffered: true })

  const sleep = (milliseconds) => new Promise((done) => setTimeout(done, milliseconds))

  const ownRequest = async (id) => {
    if (requests.has(id)) return requests.get(id)
    // 字幕がオフのときは、少しの間だけオンにしてプレーヤーに取りに行かせ、元に戻す
    const button = player()?.querySelector('.ytp-subtitles-button') // 携帯向けのページには無い
    const isShown = () => (button ? button.getAttribute('aria-pressed') === 'true' : player()?.isSubtitlesOn?.())
    const toggle = () => (player()?.toggleSubtitles ? player().toggleSubtitles() : button?.click())
    const choose = (track) => player()?.setOption?.('captions', 'track', track)
    const setting = 'yt-player-sticky-caption' // 字幕を出すかどうかを、YouTubeが覚えておく場所
    const before = localStorage.getItem(setting)
    const turnedOn = !isShown()
    if (turnedOn) toggle()
    let hasChosen = false
    for (let n = 0; n < 120 && !requests.has(id) && videoID() === id;) { // 遅い回線では、10秒近くかかる
      await sleep(100)
      if (isAdvert()) continue // 広告が終わるまで、動画の字幕は取りに行かない
      n += 1
      player()?.getAudioTrack?.()?.captionTracks?.forEach((track) => remember(track.url))
      if (n === 20 && turnedOn && !requests.has(id)) { // オンにしても取りに行かないときは、字幕を名指しで頼む
        hasChosen = true
        player()?.loadModule?.('captions')
        choose({ languageCode: captionTracks()[0]?.languageCode })
      }
    }
    if (hasChosen) choose({})
    if (turnedOn) {
      if (isShown() !== false) toggle() // 次の動画へ移っていても、表示は引き継がれているので戻す
      if (before === null) localStorage.removeItem(setting)
      else localStorage.setItem(setting, before)
    }
    return requests.get(id)
  }

  // どの字幕かを決める項目。プレーヤーが選んでいる字幕と違うことがあるので、写さない
  const trackKeys = ['v', 'lang', 'kind', 'name', 'tlang', 'variant', 'fmt']

  // noteは、うまくいかないときに原因を調べるための記録
  const captions = async (id, trackID, translateTo) => {
    const track = captionTracks().find((candidate) => candidate.vssId === trackID)
    if (!track || videoID() !== id) return { status: 0, text: '', note: '字幕が見つからない' }
    const url = new URL(track.baseUrl, location.href)
    url.searchParams.set('fmt', 'json3')
    if (translateTo) url.searchParams.set('tlang', translateTo)
    const read = async (note) => {
      const answer = await fetch(url)
      return { status: answer.status, text: await answer.text(), note }
    }
    if (!needsPermit(url)) {
      const answer = await read('印なし')
      if (answer.text) return answer
    }
    const request = await ownRequest(id)
    request?.searchParams.forEach((value, key) => {
      if (!trackKeys.includes(key) && !url.searchParams.has(key)) url.searchParams.set(key, value)
    })
    const parts = ['toggleSubtitles', 'isSubtitlesOn', 'loadModule', 'setOption'].filter((name) => player()?.[name])
    return read(request ? '印あり' : `印が見つからない ${location.host} ${parts}`)
  }

  // 自動で吹き替えられた動画の、元の言語。音声が1つだけの動画では分からない
  const originalLanguage = () => {
    const tracks = (details()?.streamingData?.adaptiveFormats ?? []).map((format) => format.audioTrack).filter(Boolean)
    const original = tracks.find((track) => /original|オリジナル/i.test(track.displayName ?? ''))
      ?? tracks.find((track) => /\.4$/.test(track.id ?? ''))
    return original?.id?.split('.')[0] ?? null
  }

  // MARK: 再生

  let isOn = false // 「この声で聴く」が入っているか
  let taken = null // 声を替えている間だけ、元の速さと音の大きさを覚えておく
  let letGo = null // 元の音に戻した動画。アプリに呼ばれるまで、もう消さない
  let rate = null // アプリが決めた速さ。決めるまでは、元の速さのまま流す
  let seeks = 0
  let lastTime = 0
  let ownSeek = null

  // 完全に消音すると、窓が隠れたときにmacOS 15が映像を止める。聞こえない大きさにして避ける
  const QUIET = 0.0001
  // iPhoneでは、ページから大きさを変えられない。変えた直後だけ変わったように見えて、すぐ元に戻る。消音なら効く
  const isLocked = (element) => CSS.supports('selector(:volume-locked)') && element.matches(':volume-locked')
  let hushedAt = 0
  const hush = (element) => {
    const mustMute = isLocked(element)
    if (!mustMute && element.volume > QUIET) {
      taken.volume = element.volume // YouTubeは動画ごとに大きさを変える。元に戻すときは最後の値にする
      element.volume = QUIET
      hushedAt = performance.now()
    }
    if (element.muted !== mustMute) {
      element.muted = mustMute
      hushedAt = performance.now()
    }
  }
  const unhush = (element) => {
    element.muted = taken.muted
    element.volume = taken.volume
    if (taken.rate !== null) element.playbackRate = isAdvert() ? 1 : taken.rate
  }

  // 声を替えている間は音を消し、速さを合わせる。広告は元の音と速さのまま流す。
  // YouTubeが音や速さを戻すことがあるため、様子を見るたびに合わせ直す
  let duringAdvert = false
  const apply = () => {
    const element = video()
    if (!taken || !element) return
    if (isAdvert()) {
      if (duringAdvert) return
      duringAdvert = true
      unhush(element)
      return
    }
    duringAdvert = false
    hush(element)
    if (rate === null) return
    if (taken.rate === null) { // ここから速さを動かすので、元の様子を覚える
      taken.rate = element.playbackRate
      if (element.volume === 0) taken.volume = 0
    }
    if (Math.abs(element.playbackRate - rate) > 0.01) element.playbackRate = rate
  }
  // 広告の始まりと終わりは、プレーヤーのclassの変化で分かる
  const advertObserver = new MutationObserver(apply)

  const seize = () => {
    if (!taken) {
      const element = video()
      duringAdvert = isAdvert() // 広告から始まったときは、まだ何も変えていない
      taken = {
        rate: null,
        // 利用者が消していた音は、戻すときも消しておく。iPhoneと広告では、YouTubeが消音で始めることがあり、見分けられない
        muted: !duringAdvert && !isLocked(element) && (player().isMuted?.() ?? element.muted),
        // 前に小さくしたまま残った音は、元の大きさが分からない
        volume: element.volume > QUIET || element.volume === 0 ? element.volume : 1,
      }
    }
    advertObserver.observe(player(), { attributes: true, attributeFilter: ['class'] })
  }
  // アプリが動画に気付くまでには、少し間がある。その間に元の声が漏れないよう、鳴り始める前に自分で消す
  const claim = () => {
    const id = isOn && !taken ? videoID() : null
    if (id && id !== letGo) seize()
  }
  // 次の動画へ移ると、YouTubeが音の大きさを設定し直す。元の声が漏れないよう、その場で消す。
  // volumechangeは、直後に次の動画を読み込むと届かない
  for (const change of ['volumechange', 'loadstart', 'play', 'playing']) {
    document.addEventListener(change, ({ target }) => {
      if (target !== video()) return
      if (change === 'volumechange' && performance.now() - hushedAt < 10) return // 消した直後に戻されたら、続けて争わない
      claim()
      apply()
    }, true)
  }

  document.addEventListener('seeking', ({ target }) => {
    if (target !== video() || isAdvert()) return
    const byApp = ownSeek && performance.now() < ownSeek.until && Math.abs(target.currentTime - ownSeek.time) < 1
    if (!byApp && Math.abs(target.currentTime - lastTime) > 1) seeks += 1
    lastTime = target.currentTime
  }, true)

  const koekae = {
    // 開いている動画の情報。まだ読み込めていなければnull
    video() {
      const id = videoID()
      const info = details()?.videoDetails
      if (!id || info?.videoId !== id) return null
      return {
        id,
        title: info.title ?? '',
        isLive: Boolean(info.isLive || info.isUpcoming),
        isPlayable: (details().playabilityStatus?.status ?? 'OK') === 'OK',
        originalLanguage: originalLanguage(),
        tracks: captionTracks().map(({ vssId, languageCode, kind }) => (
          { id: vssId, language: languageCode, isAutomatic: kind === 'asr' })),
      }
    },
    state() {
      const element = video()
      apply()
      if (element && !isAdvert()) lastTime = element.currentTime
      return {
        videoID: videoID(),
        time: element?.currentTime ?? 0,
        isPaused: element?.paused ?? true,
        hasStarted: (element?.played.length ?? 0) > 0,
        hasEnded: element?.ended ?? false,
        isAdvert: isAdvert(),
        seeks,
        isReady: (element?.readyState ?? 0) > 2,
      }
    },
    captions,
    setOn(value) {
      isOn = value
      if (!isOn) return
      letGo = null
      claim()
      apply()
    },
    take() {
      if (!video()) return
      seize()
      letGo = null
      rate = 1
      apply()
    },
    release() {
      const element = video()
      if (taken && element) unhush(element)
      taken = null
      rate = null
      letGo = videoID()
    },
    setRate(value) {
      rate = value
      apply()
    },
    setPlaying(playing) {
      const element = video()
      if (!element || element.paused === !playing) return
      if (playing) (player().playVideo ? player().playVideo() : element.play())
      else (player().pauseVideo ? player().pauseVideo() : element.pause())
    },
    seek(time) {
      const element = video()
      if (!element) return
      ownSeek = { time, until: performance.now() + 3000 }
      if (player().seekTo) player().seekTo(time, true)
      else element.currentTime = time
    },
  }
  Object.defineProperty(window, 'koekae', { value: Object.freeze(koekae) })
})()
