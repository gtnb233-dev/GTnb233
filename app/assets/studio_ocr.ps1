$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null=[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
$null=[Windows.Storage.Streams.IRandomAccessStream,Windows.Storage.Streams,ContentType=WindowsRuntime]
$null=[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null=[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]
$asTask=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetGenericArguments().Count -eq 1 } | Select-Object -First 1
function Wait-StudioOperation($Action,[Type]$ResultType) {
 $future=$asTask.MakeGenericMethod($ResultType).Invoke($null,@($Action))
 if (-not $future.Wait(15000)) { throw 'OCR timeout' }
 return $future.Result
}
$path=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))
$file=Wait-StudioOperation ([Windows.Storage.StorageFile]::GetFileFromPathAsync($path)) ([Windows.Storage.StorageFile])
$stream=Wait-StudioOperation ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
try {
 $decoder=Wait-StudioOperation ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
 if ([math]::Max($decoder.PixelWidth,$decoder.PixelHeight) -gt [Windows.Media.Ocr.OcrEngine]::MaxImageDimension) {throw 'Image too large'}
 $bitmap=Wait-StudioOperation ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
 # Numeric field books use Latin identifiers and decimal points even on Chinese desktops.
 $language=[Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages | Where-Object { $_.LanguageTag -like 'en-*' } | Select-Object -First 1
 $engine=if($language){ [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($language) }else{ [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages() }
 if (-not $engine) {throw 'No installed OCR language'}
 $result=Wait-StudioOperation ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
 # WinRT can return column-major lines. Reassemble rows before handing them to the editor.
 $words=foreach($line in $result.Lines){
   foreach($word in $line.Words){
     $box=$word.BoundingRect
     [pscustomobject]@{X=$box.X;Right=($box.X+$box.Width);Y=$box.Y+$box.Height/2;H=$box.Height;Text=$word.Text}
   }
 }
 function Write-StudioRow($items){
   $cells=[Text.StringBuilder]::new()
   $prev=$null
   foreach($item in ($items | Sort-Object X)){
     if($prev -and $item.X-$prev.Right -gt 0.65*[math]::Max($prev.H,$item.H)){ $null=$cells.Append([char]9) }
     $null=$cells.Append($item.Text)
     $prev=$item
   }
   [Console]::WriteLine($cells.ToString())
 }
 $row=[Collections.Generic.List[object]]::new()
 foreach($word in ($words | Sort-Object Y)){
   if($row.Count -and $word.Y-$row[0].Y -gt 0.6*[math]::Max($row[0].H,$word.H)){
     Write-StudioRow $row
     $row.Clear()
   }
   $row.Add($word)
 }
 if($row.Count){Write-StudioRow $row}
} finally {
 if ($bitmap) { $bitmap.Dispose() }
 $stream.Dispose()
}
