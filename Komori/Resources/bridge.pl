use DynaLoader;
my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die "load failed";
my $sym = DynaLoader::dl_find_symbol($lib, "komori_stream") or die "symbol missing";
DynaLoader::dl_install_xsub("main::komori_stream", $sym);
komori_stream();
