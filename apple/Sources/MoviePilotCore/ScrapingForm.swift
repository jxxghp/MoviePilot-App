// 由 shared/forms/scraping.json 生成，请通过 tools/sync-all.py 同步。
/// 按媒体分组排序的刮削设置。
public enum ScrapingForm {
  public static let fields: [ScrapingField] = [
    ScrapingField(
      "电影", "movie_nfo", "NFO 元数据", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_poster", "海报", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_backdrop", "背景图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_logo", "透明标志", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_disc", "光盘图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_banner", "横幅图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_thumb", "缩略图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_clearart", "透明艺术图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电影", "movie_landscape", "横版缩略图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_nfo", "NFO 元数据", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_poster", "海报", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_backdrop", "背景图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_logo", "透明标志", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_banner", "横幅图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_thumb", "缩略图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_clearart", "透明艺术图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "电视剧", "tv_landscape", "横版缩略图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分季", "season_nfo", "NFO 元数据", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分季", "season_poster", "海报", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分季", "season_backdrop", "背景图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分季", "season_banner", "横幅图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分季", "season_thumb", "缩略图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分季", "season_landscape", "横版缩略图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分集", "episode_nfo", "NFO 元数据", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "分集", "episode_thumb", "缩略图", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "音乐", "music_nfo", "NFO 元数据", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "音乐", "music_poster", "海报", "missingOnly",
      ["skip", "missingOnly", "overwrite"],
      ["跳过", "仅补缺", "覆盖"]),
    ScrapingField(
      "音乐", "music_lyrics", "歌词", "upgrade",
      ["skip", "missingOnly", "overwrite", "upgrade"],
      ["跳过", "仅补缺", "覆盖", "质量升级"]),
  ]
}
