function didFinishCommand ()
{
   TextMate.isBusy = false;
}

// cmd is a complete, shell-escaped command line (built by hg_log.rb)
function run_command ( cmd )
{
   TextMate.isBusy = true;
   TextMate.system(cmd, didFinishCommand);
}

/* show: files + hide-button,  hide: show-button.. */
function show_files( base_id )
{
   document.getElementById( base_id ).style.display = 'block';
   document.getElementById( base_id+'_show' ).style.display = 'none';
   document.getElementById( base_id+'_hide' ).style.display = 'inline';
}

/* hide: files + hide-button,  show: show-button.. */
function hide_files( base_id )
{
   document.getElementById( base_id ).style.display = 'none';
   document.getElementById( base_id+'_show' ).style.display = 'inline';
   document.getElementById( base_id+'_hide' ).style.display = 'none';
}
