# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.016';

requires 'Carp';
requires 'DBD::SQLite';
requires 'DBI';
requires 'Digest::MD5';
requires 'Encode';
requires 'Fcntl';
requires 'FindBin';
requires 'Getopt::Long';
requires 'IO::Compress::Gzip';
requires 'MIME::Base64';
requires 'Net::DNS';
requires 'Pod::Usage';
requires 'Socket';
requires 'Time::Local';

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';
};

on 'test' => sub {
	requires 'Errno';
	requires 'File::Temp';
	requires 'IO::Uncompress::Gunzip';
	requires 'POSIX';
	requires 'Test::More';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
