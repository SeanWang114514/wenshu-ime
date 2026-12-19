cd 'D:/VibeCoding/wenshu-ime'
Remove-Item 'dev/doc2.ps1' -Force -ErrorAction SilentlyContinue
git add -A 2>&1 | Out-Null
$st = git status --porcelain | Measure-Object | Select-Object -Expand Count
'staged entries: ' + $st
git -c user.name='SeanWang' -c user.email='sean@local' commit -m 'chore: 清理冗余备份与历史产物；gpt2 只保留一份；构建默认清 stage' -q 2>&1
git log --oneline -3
git status --porcelain | Select-Object -First 10