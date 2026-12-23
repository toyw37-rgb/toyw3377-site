# toyw3377-site

`site` フォルダの中身が、10分ごとに https://kage-lab.site/ へ反映されます。

- このリポジトリは公開です。パスワード、APIキー、個人情報は入れないでください。
- `site` に置けるのは、HTML、CSS、JavaScript、画像などのファイルだけです。PHPなどが混ざると反映が止まります。
- `site` から消したファイルは、サイトからも消えます。
- 反映の結果: https://kage-lab.site/deploy-status.txt
- `server/deploy-kage-lab.sh` はサーバーで動いているプログラムの控えです。ここを書き換えても、サーバー側は変わりません。
- `apps` と `server/deploy.sh` は、以前の公開先（toyw3377.com/apps/）用です。今は使っていません。
