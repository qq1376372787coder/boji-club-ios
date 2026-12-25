新手短片「薄肌的一天」的音频放在这个文件夹（整个文件夹已作为资源引用加入工程，放进来重新编译即可）。

BojiFilm_bgm.m4a                             背景音乐（已放好：原创合成曲，脚本 scripts/make_film_bgm.py）
BojiFilm_vo01 … BojiFilm_vo07, BojiFilm_vo09  女声配音
BojiFilm_vo08_muscle / _fatloss / _toning / _strength / _habit   按目标的结尾那句

缺哪个就跳过哪个：没有配音照样有字幕，没有背景音乐会用合成鼓点垫底。
放入或替换文件后请 Product › Clean Build Folder 再编译（Xcode 有时不会察觉文件夹里的变化）。
文案、语气和批量生成脚本见工程根目录「新手短片_配音与音乐.md」：
  scripts/make_film_voice_mimo.py  小米 MiMo-V2.5-TTS（冰糖 / 茉莉，可先 --audition 试听）
  scripts/make_film_voice.py       微软 Azure
  scripts/make_film_voice_volc.py  火山引擎 · 豆包语音 2.0（可先 --audition 试听挑声音）
