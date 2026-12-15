@echo off
setlocal
rem 配るのはこの .cmd 1本だけで、.ps1 は配らない（pnpm の run-script は cmd.exe を
rem 使うので、PowerShell から直接叩く経路は契約に無い）。
rem
rem `set DOTENV_PRIVATE_KEY` は名前が前方一致する変数だけを列挙し、1件も無ければ
rem errorlevel 1 を返す。`env | grep` 相当の行走査と違い、値の中身を行として読まない
rem ため、改行を含む値を持つ無関係な変数に影響されない。
set DOTENV_PRIVATE_KEY >nul 2>&1
if errorlevel 1 (
  echo _dotenvx: no DOTENV_PRIVATE_KEY* found in the environment 1>&2
  echo _dotenvx:   supply it via 'karakuri-run', or set it directly as an 1>&2
  echo _dotenvx:   environment variable ^(e.g. from CI secrets^) 1>&2
  exit /b 1
)

rem call を使うのは、解決先が別の .cmd/.bat（npm の bin スタブ等）だった場合に制御が
rem 戻らず errorlevel の伝播が漏れるという古典的な罠を避けるため。call が無いと、
rem 解決先がバッチファイルのときこの行で処理がそちらへ移り、以降の exit /b が
rem 実行されないまま終わる。
call dotenvx %*
exit /b %errorlevel%
