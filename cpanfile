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
requires 'Socket';
requires 'Pod::Usage';
requires 'Time::Local';

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';
};

on 'test' => sub {
	requires 'File::Temp';
	requires 'IO::Uncompress::Gunzip';
	requires 'Test::More';
};
