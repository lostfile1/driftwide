package main

import "time"

type Bucket struct {
	tokens float64
	rate   float64
	burst  float64
	last   time.Time
}

func NewBucket(rate, burst float64) *Bucket {
	return &Bucket{tokens: burst, rate: rate, burst: burst, last: time.Now()}
}

func (b *Bucket) Allow(n float64) bool {
	now := time.Now()
	b.tokens += now.Sub(b.last).Seconds() * b.rate
	if b.tokens > b.burst {
		b.tokens = b.burst
	}
	b.last = now
	if b.tokens < n {
		return false
	}
	b.tokens -= n
	return true
}
