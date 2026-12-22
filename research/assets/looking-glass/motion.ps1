# Run in an interactive Windows guest. Press Escape to finish early.
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$w=[Windows.Window]::new()
$w.Title='Looking Glass transport test'
$w.WindowStyle='None'
$w.ResizeMode='NoResize'
$w.WindowState='Maximized'
$w.Topmost=$true
$w.Background=[Windows.Media.Brushes]::MidnightBlue
$canvas=[Windows.Controls.Canvas]::new()
$w.Content=$canvas
$canvas.ClipToBounds=$true
$layer=[Windows.Controls.Canvas]::new()
$null=$canvas.Children.Add($layer)
$r=[Random]::new(73)
foreach($i in 0..399){
 $b=[Windows.Shapes.Rectangle]::new()
 $b.Width=$r.Next(25,160);$b.Height=$r.Next(25,180)
 $b.Fill=[Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb($r.Next(18,100),$r.Next(55,165),$r.Next(100,190)))
 [Windows.Controls.Canvas]::SetTop($b,$r.Next(-100,1120))
 [Windows.Controls.Canvas]::SetLeft($b,$r.Next(-150,2600))
 $null=$layer.Children.Add($b)
}
$move=[Windows.Media.TranslateTransform]::new()
$layer.RenderTransform=$move
$a=[Windows.Media.Animation.DoubleAnimation]::new(0,-640,[Windows.Duration]::new([timespan]::FromSeconds(3)))
$a.AutoReverse=$true;$a.RepeatBehavior=[Windows.Media.Animation.RepeatBehavior]::Forever
$w.add_KeyDown({if($_.Key -eq 'Escape'){$w.Close()}})
$t=[Windows.Threading.DispatcherTimer]::new()
$t.Interval=[timespan]::FromSeconds(228)
$t.add_Tick({$t.Stop();$w.Close()})
$t.Start()
$move.BeginAnimation([Windows.Media.TranslateTransform]::XProperty,$a)
$null=$w.ShowDialog()
