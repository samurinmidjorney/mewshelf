# TinyASR

Speech recognition for dictation in the chat. An unchanged copy of the sources of
[dkaraush/tinyasr](https://github.com/dkaraush/tinyasr) at commit `39021c5372df3d311c9968583c60331e03ab097b`,
licensed under the [GNU General Public License v3.0 or later](tinyasr/LICENSE).

`Tools/tinyasr.sh` builds it. The models are not stored here: Mewshelf downloads them from the same commit
when dictation is first used, and checks them against the sums in `App/Services/Speech.swift`.
