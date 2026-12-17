# Show-StartFailure.ps1 - NextChair.cmd runs this when the program ended with an error right after starting.
Add-Type -AssemblyName System.Windows.Forms
[void][System.Windows.Forms.MessageBox]::Show("넥스트체어가 시작하지 못했습니다.`r`n`r`n방금 업데이트했다면 같은 폴더의 'Restore-Previous.cmd'를 실행하세요.`r`n계속 안 되면 전체 zip으로 다시 설치하세요.", '넥스트체어', 'OK', 'Warning')
