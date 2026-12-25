# 0095-dev-rebuild

### `kt-dev-rebuild` の成功時の案内とパスの変換

- 要精査 `kt-dev-rebuild` は、成功したときだけ、次に `kt-dev-up` を打つよう stderr に示す（テストはあるが、約束として差し出すかを決めていない）
- 要精査 `cygpath` がある環境では、ワークスペースのパスを `C:/...` の形に変換して devcontainer CLI に渡す（テストはあるが、約束として差し出すかを決めていない）
