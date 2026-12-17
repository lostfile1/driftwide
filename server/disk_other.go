//go:build !unix

package main

// Free space is unknown on this platform; set max_storage_mb in the config.
func freeBytes(path string) int64 { return -1 }
